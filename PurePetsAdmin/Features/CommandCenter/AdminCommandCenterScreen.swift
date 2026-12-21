//

/*
 
 Please continue the investigation focusing on the Pro iOS and Pro Android order notification lifecycle. Trace and verify the entire notification flow from order creation through fulfillment and delivery for these app segments, identifying any remaining gaps.
 */
//  AdminCommandCenterScreen.swift
//  PurePetsAdmin
//
//  SwiftyMax NextGen V6 redesign of the Admin command surface.
//  The Objective-C bridge, route identifiers, permissions, and live feed owners
//  remain unchanged; this file owns presentation only.
//

import SwiftUI
import Combine
import UIKit
import Firebase
@preconcurrency import FirebaseFirestore
import FirebaseAuth

// MARK: - Bridge Descriptor (Preserved Obj-C Contract)

/// A presentation-only value supplied by the Objective-C backend
/// (`AdminDashboardViewController`). Field names and types are frozen.
@objc public class AdminCommandOrbitSignalDescriptor: NSObject {
    @objc public var identifier: String = ""
    @objc public var moduleTitle: String = ""
    @objc public var title: String = ""
    @objc public var detail: String = ""
    @objc public var symbolName: String = "square.grid.2x2"
    @objc public var urgency: Int = 0
    @objc public var count: Int = 0
    @objc public var isLive: Bool = false
}

// MARK: - Internal Domain Models

struct AdminCommandOrbitSignal: Identifiable, Hashable {
    let id: String
    let moduleTitle: String
    let title: String
    let detail: String
    let symbolName: String
    let urgency: Int
    let count: Int
    let isLive: Bool

    var isAttentionBearing: Bool {
        count > 0 || isLive || urgency >= 80
    }

    fileprivate var tier: AdminCommandPriorityTier {
        if urgency >= 90 || urgency == 2 { return .critical }
        if urgency >= 50 || urgency == 1 { return .elevated }
        return isAttentionBearing ? .watch : .ready
    }
}

struct AdminCommandOrbitReadiness: Equatable {
    let loadingAreas: [String]
    let failedAreas: [String]
    let updatedAt: Date?
}

struct AdminCommandOrbitSnapshot: Equatable {
    var signals: [AdminCommandOrbitSignal]
    var displayName: String
    var avatarURL: String
    var roleName: String
    var capabilityCount: Int
    var isInitialized: Bool

    static let empty = AdminCommandOrbitSnapshot(
        signals: [],
        displayName: "",
        avatarURL: "",
        roleName: "",
        capabilityCount: 0,
        isInitialized: false
    )
}

enum AdminCommandOrbitPhase: Equatable {
    case connecting
    case loading
    case ready
    case allClear
    case degradedEmpty
    case denied
}

fileprivate enum AdminCommandPriorityTier: Int, Comparable {
    case critical = 0
    case elevated = 1
    case watch = 2
    case ready = 3

    static func < (lhs: AdminCommandPriorityTier, rhs: AdminCommandPriorityTier) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var tone: AdminCommandTone {
        switch self {
        case .critical: return .critical
        case .elevated: return .elevated
        case .watch: return .info
        case .ready: return .stable
        }
    }

    var localizedLabel: String {
        switch self {
        case .critical: return Language.get("AdminCommandCenter_Priority_Critical", alter: nil)
        case .elevated: return Language.get("AdminCommandCenter_Priority_Elevated", alter: nil)
        case .watch: return Language.get("AdminCommandCenter_Priority_Watch", alter: nil)
        case .ready: return Language.get("AdminCommandCenter_Priority_Normal", alter: nil)
        }
    }
}

// MARK: - Observable Store

@MainActor
final class AdminCommandCenterStore: ObservableObject {
    @Published var snapshot: AdminCommandOrbitSnapshot = .empty
    @Published var readiness: AdminCommandOrbitReadiness = .init(loadingAreas: [], failedAreas: [], updatedAt: nil)
    @Published var localeCode: String = Language.currentLanguageCode()
    @Published private(set) var canAccessHotel = false
    @Published private(set) var canOpenWantedPets = false
    @Published private(set) var canOpenServices = false
    @Published private(set) var canOpenPayments = false
    @Published private(set) var canOpenDelivery = false
    @Published private(set) var canOpenFulfillment = false
    @Published private(set) var revision: Int = 0

    var onRoute: ((String) -> Void)?
    var onRefresh: (() -> Void)?
    var onRequestLogout: (() -> Void)?
    var onToggleLanguage: (() -> Void)?
    var onSelectTab: ((Int) -> Void)?

    func apply(
        displayName: String?,
        avatarURL: String?,
        roleName: String?,
        capabilityCount: Int,
        signals: [AdminCommandOrbitSignalDescriptor],
        animated: Bool
    ) {
        let mapped = signals.prefix(6).map { descriptor in
            AdminCommandOrbitSignal(
                id: descriptor.identifier,
                moduleTitle: descriptor.moduleTitle,
                title: descriptor.title,
                detail: descriptor.detail,
                symbolName: descriptor.symbolName.isEmpty ? "square.grid.2x2" : descriptor.symbolName,
                urgency: descriptor.urgency,
                count: descriptor.count,
                isLive: descriptor.isLive
            )
        }
        let nextSnapshot = AdminCommandOrbitSnapshot(
            signals: mapped,
            displayName: displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            avatarURL: avatarURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            roleName: roleName ?? "",
            capabilityCount: capabilityCount,
            isInitialized: true
        )

        let change = {
            self.snapshot = nextSnapshot
            self.revision += 1
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            withAnimation(.easeOut(duration: 0.18)) {
                change()
            }
        } else {
            change()
        }
    }

    func applyReadiness(loadingAreas: [String], failedAreas: [String], updatedAt: Date?) {
        let nextReadiness = AdminCommandOrbitReadiness(
            loadingAreas: loadingAreas,
            failedAreas: failedAreas,
            updatedAt: updatedAt
        )
        let change = {
            self.readiness = nextReadiness
            self.revision += 1
        }
        if UIAccessibility.isReduceMotionEnabled {
            change()
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                change()
            }
        }
    }

    func applyHotelAccess(_ allowed: Bool) {
        guard canAccessHotel != allowed else { return }
        canAccessHotel = allowed
        revision += 1
    }

    func applyWantedPetsAccess(_ allowed: Bool) {
        guard canOpenWantedPets != allowed else { return }
        canOpenWantedPets = allowed
        revision += 1
    }

    func applyServicesAccess(_ allowed: Bool) {
        guard canOpenServices != allowed else { return }
        canOpenServices = allowed
        revision += 1
    }

    func applyWorkAccess(payments: Bool, delivery: Bool, fulfillment: Bool) {
        guard canOpenPayments != payments ||
              canOpenDelivery != delivery ||
              canOpenFulfillment != fulfillment else { return }
        canOpenPayments = payments
        canOpenDelivery = delivery
        canOpenFulfillment = fulfillment
        revision += 1
    }
}

// MARK: - Hosting Controller (Preserved Obj-C Bridge)

@MainActor
@objcMembers
public final class AdminCommandOrbitHostingController: UIViewController {

    public var onRoute: ((String) -> Void)? {
        didSet { store.onRoute = onRoute }
    }
    public var onRefresh: (() -> Void)? {
        didSet { store.onRefresh = onRefresh }
    }
    public var onRequestLogout: (() -> Void)? {
        didSet { store.onRequestLogout = onRequestLogout }
    }
    public var onToggleLanguage: (() -> Void)? {
        didSet { store.onToggleLanguage = onToggleLanguage }
    }
    public var onSelectTab: ((Int) -> Void)? {
        didSet { store.onSelectTab = onSelectTab }
    }

    let store: AdminCommandCenterStore
    private var hostingController: UIHostingController<AdminCommandCenterScreenView>?

    public init() {
        let store = AdminCommandCenterStore()
        store.localeCode = Language.currentLanguageCode()
        self.store = store
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        modalPresentationCapturesStatusBarAppearance = true
    }

    public required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        edgesForExtendedLayout = .all
        extendedLayoutIncludesOpaqueBars = true

        let root = AdminCommandCenterScreenView(store: store)
        let host = UIHostingController(rootView: root)
        host.view.backgroundColor = .clear
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
        hostingController = host
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        configureScrollViews(in: view)
        hostingController?.view.frame = view.bounds
        hostingController?.view.setNeedsLayout()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        NotificationCenter.default.post(name: NSNotification.Name("AdminCommandCenterHomeDidAppearNotification"), object: nil)
    }

    public override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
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

    private func configureScrollViews(in container: UIView) {
        for subview in container.subviews {
            if let scrollView = subview as? UIScrollView {
                scrollView.delaysContentTouches = false
                scrollView.canCancelContentTouches = true
            }
            configureScrollViews(in: subview)
        }
    }

    public func applyIdentityDisplayName(
        _ displayName: String?,
        avatarURL: String?,
        roleName: String?,
        capabilityCount: Int,
        signals: [AdminCommandOrbitSignalDescriptor],
        animated: Bool
    ) {
        DispatchQueue.main.async { [weak self] in
            self?.store.apply(
                displayName: displayName,
                avatarURL: avatarURL,
                roleName: roleName,
                capabilityCount: capabilityCount,
                signals: signals,
                animated: animated
            )
        }
    }

    /// Compatibility seam for existing Objective-C callers that do not supply
    /// profile presentation data. It preserves the latest known identity.
    public func applyRoleName(_ roleName: String?, capabilityCount: Int, signals: [AdminCommandOrbitSignalDescriptor], animated: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.store.apply(
                displayName: self.store.snapshot.displayName,
                avatarURL: self.store.snapshot.avatarURL,
                roleName: roleName,
                capabilityCount: capabilityCount,
                signals: signals,
                animated: animated
            )
        }
    }

    public func applyReadinessWithLoadingAreas(_ loadingAreas: [String], failedAreas: [String], updatedAt: Date?) {
        DispatchQueue.main.async { [weak self] in
            self?.store.applyReadiness(loadingAreas: loadingAreas, failedAreas: failedAreas, updatedAt: updatedAt)
        }
    }

    public func applyHotelAccess(_ allowed: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.store.applyHotelAccess(allowed)
        }
    }

    public func applyWantedPetsAccess(_ allowed: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.store.applyWantedPetsAccess(allowed)
        }
    }

    public func applyServicesAccess(_ allowed: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.store.applyServicesAccess(allowed)
        }
    }

    @objc(applyWorkAccessWithPayments:delivery:fulfillment:)
    public func applyWorkAccess(payments: Bool, delivery: Bool, fulfillment: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.store.applyWorkAccess(payments: payments, delivery: delivery, fulfillment: fulfillment)
        }
    }
}

// MARK: - Apple-Grade Concentric Continuous Corner System

/// Sovereign single source of truth for all corner radii across the Admin Command Center.
/// Strictly enforces mathematical concentricity (R_inner = R_outer - padding)
/// and Apple Human Interface Guidelines continuous squircle curvature (CACornerCurveContinuous).
enum CommandCorner {
    /// Hero focal containers, top navigation bar cockpit surface (24pt)
    static let hero: CGFloat = 24

    /// Primary sovereign cards, section decks, large panels, modal sheets (22pt — PPCornerCard)
    static let container: CGFloat = 22

    /// Card corner radius alias (22pt)
    static let card: CGFloat = 22

    /// Action tiles, interactive sub-cards, module cards, primary rows, major buttons (16pt — PPCorner16)
    static let tile: CGFloat = 16

    /// Control elements, squircle icon wells, standard buttons, text inputs, search fields (12pt — PPCornerSmall)
    static let control: CGFloat = 12

    /// Badges, chips, tags, small indicator plates, counter plates (8pt)
    static let chip: CGFloat = 8

    /// Micro progress tracks, step markers, indicator notches, shimmer placeholders (4pt)
    static let micro: CGFloat = 4
}

// MARK: - Command Center Presentation

private enum AdminCommandMetric {
    static let pageMargin: CGFloat = 20
    static let surfaceRadius: CGFloat = CommandCorner.container
    static let minimumActionHeight: CGFloat = 52
    static let tabBarBottomInset: CGFloat = 124
}

private enum AdminCommandTypography {
    static let decisionTitle = Font.custom("Beiruti-Bold", size: 26, relativeTo: .title)
}

enum AdminCommandInk {
    static let primary = AdminSurface.primaryText.opacity(0.86)
    static let secondary = AdminSurface.primaryText.opacity(0.72)
    static let tertiary = AdminSurface.primaryText.opacity(0.58)
}

fileprivate enum AdminCommandTone: Equatable {
    case critical
    case elevated
    case stable
    case info
    case muted

    var color: Color {
        switch self {
        case .critical: return Color(uiColor: .ppPressedAction)
        case .elevated: return AdminSurface.primaryText
        case .stable: return AdminSurface.primaryText
        case .info: return AdminSurface.primaryPressed
        case .muted: return AdminCommandInk.secondary
        }
    }

    var accent: Color {
        switch self {
        case .critical: return Color(uiColor: .ppPressedAction)
        case .elevated: return Color(uiColor: .ppWarning)
        case .stable: return Color(uiColor: .ppSuccess)
        case .info: return AdminSurface.primary
        case .muted: return AdminCommandInk.tertiary
        }
    }

    var softFill: Color {
        switch self {
        case .critical: return Color(uiColor: .ppSoftRose)
        case .elevated: return Color(uiColor: .ppMineralBeige)
        case .stable: return Color(uiColor: .ppQuietLilac)
        case .info: return Color(uiColor: .ppSoftRose)
        case .muted: return AdminSurface.control
        }
    }

    var actionFill: Color {
        switch self {
        case .critical: return Color(uiColor: .ppPressedAction)
        default: return AdminSurface.primaryPressed
        }
    }

    var symbol: String {
        switch self {
        case .critical: return "exclamationmark.triangle.fill"
        case .elevated: return "exclamationmark.circle.fill"
        case .stable: return "checkmark.shield.fill"
        case .info: return "arrow.triangle.2.circlepath"
        case .muted: return "shield"
        }
    }
}

private struct CommandSoftSurfaceModifier: ViewModifier {
    let radius: CGFloat
    let fill: Color
    let borderOpacity: Double

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(AdminSurface.hairline.opacity(borderOpacity), lineWidth: 1)
            }
    }
}

private extension View {
    func commandSoftSurface(
        radius: CGFloat = AdminCommandMetric.surfaceRadius,
        fill: Color = AdminSurface.surface,
        borderOpacity: Double = 0.72
    ) -> some View {
        modifier(CommandSoftSurfaceModifier(radius: radius, fill: fill, borderOpacity: borderOpacity))
    }
}

// A descriptor can be a permitted destination with no work. Never count it as
// a task. The dashboard already limits this projection to six destinations.
private struct CommandPriorityQueue {
    let work: [AdminCommandOrbitSignal]
    let shortcuts: [AdminCommandOrbitSignal]
    let status: CommandHeaderSourceStatus
    let lastChecked: String?
    private let failed: Set<String>
    private let loading: Set<String>

    init(snapshot: AdminCommandOrbitSnapshot, readiness: AdminCommandOrbitReadiness,
         status: CommandHeaderSourceStatus, lastChecked: String?) {
        var seen = Set<String>()
        let routes = snapshot.signals.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
        work = routes.filter(\.isAttentionBearing).sorted { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if lhs.urgency != rhs.urgency { return lhs.urgency > rhs.urgency }
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.id < rhs.id
        }
        shortcuts = routes.filter { !$0.isAttentionBearing }
        self.status = status
        self.lastChecked = lastChecked
        failed = Set(readiness.failedAreas)
        loading = Set(readiness.loadingAreas)
    }

    func context(for signal: AdminCommandOrbitSignal) -> String {
        // Both low-stock signals come from the same inventory feed.
        let area = signal.id == "pharmacy" ? "accessories" : signal.id
        let severity = signal.tier.localizedLabel
        if failed.contains(area) {
            return [severity, Language.get("AdminCommandCenter_SourceIssue_Title", alter: nil)].joined(separator: " · ")
        }
        if loading.contains(area) {
            return [severity, Language.get("AdminCommandCenter_LoadingSources", alter: nil)].joined(separator: " · ")
        }
        return severity
    }

    var summary: String {
        if let first = work.first { return first.title }
        if status == .noReportedIssues {
            return Language.get("AdminCommandCenter_AllClear_Detail", alter: nil)
        }
        return status.title
    }
}

private extension AdminCommandOrbitSignal {
    var destination: String { moduleTitle.isEmpty ? title : moduleTitle }

    var actionLabel: String {
        let template = Language.get("AdminCommandCenter_PrimaryAction_Format", alter: nil)
        return String(format: template, "\u{2068}\(destination)\u{2069}")
    }
}

// Use the usable column width, not the size of the physical iPad. AnyLayout
// keeps the same child views and their state objects when a window resizes.
private struct CommandTabletLayout {
    let width: CGFloat
    let typeSize: DynamicTypeSize
    let gutter: CGFloat = 16

    var pairsDecision: Bool { width >= 880 && typeSize < .xxLarge }
    var pairsModules: Bool { width >= 960 && typeSize < .xxLarge }
    var decisionWidth: CGFloat { pairsDecision ? floor((width - gutter) * 0.52) : width }
    var registerWidth: CGFloat { pairsDecision ? width - decisionWidth - gutter : width }
    var moduleWidth: CGFloat { pairsModules ? floor((width - gutter) / 2) : width }
    var gap: CGFloat { width >= 960 ? 24 : 18 }

    func layout(paired: Bool) -> AnyLayout {
        paired ? AnyLayout(HStackLayout(alignment: .top, spacing: gutter))
               : AnyLayout(VStackLayout(alignment: .leading, spacing: gap))
    }
}

struct AdminCommandCenterScreenView: View {
    @ObservedObject var store: AdminCommandCenterStore
    @ObservedObject private var branchContext = BranchContextStore.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingSourceIssueDetails = false
    @State private var isShowingBranchSelection = false
    @State private var isShowingSidePanel = false

    private var isTabletHome: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var currentBranchDisplayName: String {
        if let branch = branchContext.activeBranch {
            let name = branch.localizedName().trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? L10n("AdminCommandCenter_Header_UnnamedBranch") : name
        }
        if branchContext.isGlobalAccess { return L10n("BranchContext_AllBranches_Global") }
        return L10n(canSwitchBranch ? "BranchContext_SelectBranch_Prompt" : "BranchPicker_Journal_NoBranch")
    }

    private var canSwitchBranch: Bool {
        branchContext.canSwitchBranch
    }

    private var locale: Locale {
        Locale(identifier: store.localeCode == "ar" ? "ar_QA" : "en_QA")
    }

    private var direction: LayoutDirection {
        store.localeCode == "ar" ? .rightToLeft : .leftToRight
    }

    private var phase: AdminCommandOrbitPhase {
        let snapshot = store.snapshot
        if !snapshot.isInitialized { return .connecting }
        if snapshot.roleName.isEmpty { return .denied }
        if !store.readiness.loadingAreas.isEmpty,
           snapshot.signals.isEmpty,
           store.readiness.failedAreas.isEmpty {
            return .loading
        }
        if !store.readiness.failedAreas.isEmpty, snapshot.signals.isEmpty {
            return .degradedEmpty
        }
        if snapshot.signals.isEmpty { return .allClear }
        return .ready
    }

    var body: some View {
        GeometryReader { geometry in
            let safeTop = max(geometry.safeAreaInsets.top, PPStatusBarHelper.statusBarHeight, 44)
            let isRegular = geometry.size.width >= 760 && dynamicTypeSize < .xxLarge
            let isLandscape = geometry.size.width > geometry.size.height
            let ipadMaxWidth: CGFloat = 1160
            let heroInset = AdminCommandMetric.pageMargin
            let contentAvailableWidth = max(1, min(ipadMaxWidth, geometry.size.width - 2 * heroInset))

            // Large text and compact-height windows need the header to scroll
            // with the existing content, rather than consume its whole viewport.
            let scrollsHeader = dynamicTypeSize >= .xxLarge || geometry.size.height < 600

            ZStack(alignment: .trailing) {
                VStack(spacing: 0) {
                    if !scrollsHeader {
                        fixedNavBar(safeTop: safeTop, isRegular: isRegular, containerWidth: contentAvailableWidth)
                    }

                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 0) {
                            if scrollsHeader {
                                fixedNavBar(safeTop: safeTop, isRegular: isRegular, containerWidth: contentAvailableWidth)
                            }

                            VStack(alignment: .leading, spacing: AdminSectionSpacing.interSection(isRegular: isRegular)) {
                                phaseContent(isRegular: isRegular, isLandscape: isLandscape, containerWidth: contentAvailableWidth)
                            }
                            .padding(.horizontal, AdminCommandMetric.pageMargin)
                            .padding(.top, isTabletHome ? 16 : 12)
                            .padding(.bottom, isTabletHome ? max(136, geometry.safeAreaInsets.bottom + 104) : max(geometry.safeAreaInsets.bottom + 88, AdminCommandMetric.tabBarBottomInset))
                            .frame(maxWidth: contentAvailableWidth + 2 * heroInset)
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .clipped()
                    .scrollBounceBehavior(.always, axes: .vertical)
                    .refreshable {
                        refresh()
                        try? await Task.sleep(nanoseconds: 650_000_000)
                    }
                }
                .background(AdminSurface.background.ignoresSafeArea())
                .accessibilityHidden(isShowingSidePanel)

                // ORION Quick Navigation overlay.
                if isShowingSidePanel {
                    Color.black.opacity(0.42)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { presentSidePanel(false) }
                        .accessibilityHidden(true)
                        .transition(.opacity)
                        .zIndex(199)

                    AdminNextGenSidePanelNav(
                        isPresented: $isShowingSidePanel,
                        displayName: store.snapshot.displayName,
                        avatarURL: store.snapshot.avatarURL,
                        roleName: roleDisplayName,
                        capabilityText: capabilityText,
                        branchName: currentBranchDisplayName,
                        canSwitchBranch: canSwitchBranch,
                        readinessText: headerSourceStatus.title,
                        readinessTone: headerSourceStatus.tone,
                        liveSystemModel: (phase == .ready || phase == .allClear) ? priorityQueue : nil,
                        currentLocaleCode: store.localeCode,
                        isRegular: isRegular,
                        safeAreaInsets: geometry.safeAreaInsets,
                        onAccount: { route("editMyAccount") },
                        onRefresh: { refresh() },
                        onLanguage: { store.onToggleLanguage?() },
                        onLogout: { store.onRequestLogout?() },
                        onSelectBranch: { isShowingBranchSelection = true },
                        onReadinessTap: headerSourceStatus.showsRecovery ? {
                            isShowingSourceIssueDetails = true
                        } : nil,
                        onLiveSystemPrimary: openPriority,
                        onRoute: { tag in route(tag) }
                    )
                    .frame(width: min(max(geometry.size.width - 16, 1), dynamicTypeSize.isAccessibilitySize ? 440 : (isRegular ? 400 : 360)))
                    .frame(maxHeight: .infinity)
                    .transition(reduceMotion ? .identity : .move(edge: .trailing))
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape) { presentSidePanel(false) }
                    .zIndex(200)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .vertical)
        .environment(\.layoutDirection, direction)
        .environment(\.locale, locale)
        .sheet(isPresented: $isShowingBranchSelection) {
            PPBranchSelectionGateView()
                .environment(\.layoutDirection, direction)
                .environment(\.locale, locale)
        }
        .sheet(isPresented: $isShowingSourceIssueDetails) {
            if headerSourceStatus.showsRecovery {
                sourceIssueSheet
                    .environment(\.layoutDirection, direction)
                    .environment(\.locale, locale)
            }
        }
        .onChange(of: headerSourceStatus.showsRecovery) { _, showsRecovery in
            if !showsRecovery { isShowingSourceIssueDetails = false }
        }
        // The shell and dashboard already refresh on appearance and on branch
        // or permission changes. Only user-initiated refreshes go through this view.
        .onReceive(
            NotificationCenter.default
                .publisher(for: Notification.Name("LanguageDidChangeNotification"))
                .receive(on: RunLoop.main)
        ) { _ in
            DispatchQueue.main.async {
                store.localeCode = Language.currentLanguageCode()
            }
        }
    }

    private func presentSidePanel(_ presented: Bool) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
            isShowingSidePanel = presented
        }
    }

    private func fixedNavBar(safeTop: CGFloat, isRegular: Bool, containerWidth: CGFloat) -> some View {
        let snapshot = store.snapshot
        return CommandCenterChrome(
            branchName: currentBranchDisplayName,
            branchCode: branchContext.activeBranch?.code ?? "",
            canSwitchBranch: canSwitchBranch,
            displayName: snapshot.displayName,
            avatarURL: snapshot.avatarURL,
            roleName: snapshot.roleName,
            accountDetail: localizedList([snapshot.roleName, snapshot.isInitialized ? capabilityText : ""].filter { !$0.isEmpty }),
            sourceStatus: headerSourceStatus,
            isRegular: isRegular,
            tabletHome: isTabletHome,
            onSelectBranch: {
                if canSwitchBranch { isShowingBranchSelection = true }
            },
            onReviewSources: { isShowingSourceIssueDetails = true },
            onAccount: { route("editMyAccount") },
            onOpenSidePanel: { presentSidePanel(true) }
        )
        .padding(.horizontal, AdminCommandMetric.pageMargin)
        .padding(.top, safeTop)
        .padding(.bottom, 6)
        .frame(maxWidth: containerWidth + 2 * AdminCommandMetric.pageMargin)
        .frame(maxWidth: .infinity)
        .zIndex(100)
    }

    @ViewBuilder
    private var sourceIssueSheet: some View {
        let sheet = CommandSourceIssueSheet(
            sourceNames: localizedAreaNames(store.readiness.failedAreas),
            detail: failedDetail,
            updatedText: feedTimeText(formatKey: "AdminCommandCenter_SourceIssue_LastChecked_Format"),
            onRetry: refresh
        )

        if #available(iOS 16.0, *) {
            sheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        } else {
            sheet
        }
    }

    @ViewBuilder
    private func phaseContent(isRegular: Bool, isLandscape: Bool, containerWidth: CGFloat) -> some View {
        switch phase {
        case .connecting, .loading:
            CommandCenterSourcePanel(
                tone: .info,
                title: L10n(phase == .connecting ? "AdminCommandCenter_Connecting" : "AdminCommandCenter_Confirming"),
                detail: L10n(phase == .connecting ? "AdminCommandCenter_Connecting_Detail" : "AdminCommandCenter_Confirming_Detail"),
                sourceNames: localizedAreaNames(store.readiness.loadingAreas),
                showsProgress: true, actionTitle: nil, action: nil
            )
        case .ready, .allClear:
            if isTabletHome {
                tabletReadyContent(containerWidth: containerWidth, isLandscape: isLandscape)
            } else {
                phoneReadyContent(containerWidth: containerWidth, isLandscape: isLandscape, isRegular: isRegular)
            }
        case .degradedEmpty:
            CommandCenterSourcePanel(
                tone: .critical,
                title: L10n("AdminCommandCenter_Offline_Title"),
                detail: L10n("AdminCommandCenter_Degraded_Generic"),
                sourceNames: localizedAreaNames(store.readiness.failedAreas),
                showsProgress: false, actionTitle: L10n("AdminCommandCenter_Retry"), action: refresh
            )
        case .denied:
            CommandCenterSourcePanel(
                tone: .muted,
                title: L10n("AdminCommandCenter_NoAccess_Title"),
                detail: L10n("AdminCommandCenter_NoAccess_Detail"),
                sourceNames: [], showsProgress: false, actionTitle: nil, action: nil
            )
        }
    }

    private var priorityQueue: CommandPriorityQueue {
        CommandPriorityQueue(
            snapshot: store.snapshot,
            readiness: store.readiness,
            status: headerSourceStatus,
            lastChecked: store.readiness.updatedAt == nil ? nil : feedTimeText(formatKey: "AdminCommandCenter_SourceIssue_LastChecked_Format")
        )
    }

    private var openPriority: (AdminCommandOrbitSignal) -> Void {
        let displayedBranch = branchContext.activeBranch?.branchID
        return { signal in
            // Do not route a tap that began on a previous branch or an old request.
            guard displayedBranch == branchContext.activeBranch?.branchID,
                  phase == .ready, store.snapshot.signals.contains(signal) else { return }
            route(signal.id)
        }
    }

    private func priorityBoard(paired: Bool) -> some View {
        CommandPriorityBoard(queue: priorityQueue, tablet: isTabletHome, paired: paired,
                             onOpen: openPriority, onRetry: refresh)
            // A branch change resets the local filter so an old severity selection
            // cannot make a new branch appear to have an empty command queue.
            .id(branchContext.activeBranch?.branchID ?? "global")
    }

    private func phoneReadyContent(containerWidth: CGFloat, isLandscape: Bool, isRegular: Bool) -> some View {
        VStack(alignment: .leading, spacing: isRegular ? 28 : 22) {
            CommandPaymentsDeliveryLaunchpad(
                canOpenPayments: store.canOpenPayments,
                canOpenDelivery: store.canOpenDelivery,
                canOpenFulfillment: store.canOpenFulfillment,
                signals: store.snapshot.signals,
                containerWidth: containerWidth,
                isTablet: false,
                onRoute: route
            )
            register(width: containerWidth, regular: isRegular, landscape: isLandscape)
            inventory(width: containerWidth, regular: isRegular, landscape: isLandscape)
            accounting(regular: isRegular)
            if store.canAccessHotel { boarding(regular: isRegular) }
            veterinary(regular: isRegular)
            CommandQuickActionsDeck(
                signals: store.snapshot.signals,
                canOpenServices: store.canOpenServices,
                isRegular: isRegular,
                isLandscape: isLandscape,
                containerWidth: containerWidth,
                onRoute: route
            )
            priorityBoard(paired: false)
        }
        .accessibilityIdentifier("admin.command.home.iphone")
    }

    private func tabletReadyContent(containerWidth: CGFloat, isLandscape: Bool) -> some View {
        let layout = CommandTabletLayout(width: containerWidth, typeSize: dynamicTypeSize)
        let pairCare = layout.pairsModules && store.canAccessHotel
        let wideCards = containerWidth >= 700 && dynamicTypeSize < .xxLarge
        let wideCare = wideCards && !pairCare
        let stockLayout = layout.layout(paired: layout.pairsModules)
        let careLayout = layout.layout(paired: pairCare)

        return VStack(alignment: .leading, spacing: layout.gap) {
            CommandPaymentsDeliveryLaunchpad(
                canOpenPayments: store.canOpenPayments,
                canOpenDelivery: store.canOpenDelivery,
                canOpenFulfillment: store.canOpenFulfillment,
                signals: store.snapshot.signals,
                containerWidth: containerWidth,
                isTablet: true,
                onRoute: route
            )

            register(width: containerWidth, regular: wideCards, landscape: isLandscape)

            stockLayout {
                inventory(width: layout.moduleWidth, regular: wideCards && !layout.pairsModules, landscape: isLandscape)
                    .frame(width: layout.moduleWidth, alignment: .topLeading)
                accounting(regular: wideCards && !layout.pairsModules)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }

            careLayout {
                if store.canAccessHotel {
                    boarding(regular: wideCare)
                        .frame(width: layout.moduleWidth, alignment: .topLeading)
                }
                veterinary(regular: wideCare)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }

            CommandTabletQuickActionGrid(
                signals: store.snapshot.signals,
                canOpenServices: store.canOpenServices,
                containerWidth: containerWidth,
                onRoute: route
            )

            priorityBoard(paired: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("admin.command.home.ipad")
    }

    private func register(width: CGFloat, regular: Bool, landscape: Bool) -> some View {
        CommandPOSDeck(
            isRegular: regular, isLandscape: landscape, containerWidth: width,
            canOpenWantedPets: store.canOpenWantedPets, onRoute: route
        )
    }

    private func inventory(width: CGFloat, regular: Bool, landscape: Bool) -> some View {
        CommandStockDeck(
            signals: store.snapshot.signals, isRegular: regular,
            isLandscape: landscape, containerWidth: width, onRoute: route
        )
    }

    private func accounting(regular: Bool) -> some View {
        VStack(alignment: .leading, spacing: AdminSectionSpacing.headerToContent(isRegular: regular)) {
            AdminSectionHeader(
                title: L10n("AdminAccounting_SectionTitle"),
                subtitle: L10n("AdminAccounting_SectionDetail"),
                eyebrow: L10n("AdminAccounting_SectionEyebrow"),
                symbol: "chart.line.uptrend.xyaxis",
                themeColor: AdminSurface.primaryText,
                state: .normal,
                isRegular: regular
            )
            CommandAccountingSovereignCard(onRoute: { route("accounting") })
        }
    }

    private func boarding(regular: Bool) -> some View {
        CommandHotelDeck(
            isRegular: regular, onRoute: route,
            onOpenReception: openReservations,
            onOpenArrivals: openReservations,
            onOpenDepartures: {
                AdminPetsHotelViewModel.shared.selectedTab = .guests
                route("hotel")
            }
        )
    }

    private func openReservations() {
        AdminPetsHotelViewModel.shared.selectedTab = .reservations
        route("hotel")
    }

    private func veterinary(regular: Bool) -> some View {
        CommandVeterinaryDeck(
            isRegular: regular, onRoute: route,
            onFilterClinics: {
                PPVeterinarianManagementStore.shared.activeFilter = .clinics
                route("vets")
            },
            onFilterDoctors: {
                PPVeterinarianManagementStore.shared.activeFilter = .doctors
                route("vets")
            },
            onQuickAdd: {
                PPVeterinarianManagementStore.shared.shouldPresentAddVet = true
                route("vets")
            }
        )
    }

    private var roleDisplayName: String {
        store.snapshot.roleName
    }

    private var capabilityText: String {
        String(format: L10n("AdminCommand_ModuleCount_Format"), store.snapshot.capabilityCount)
    }

    private var headerSourceStatus: CommandHeaderSourceStatus {
        if !store.snapshot.isInitialized { return .connecting }
        if store.snapshot.roleName.isEmpty { return .restricted }
        let readiness = store.readiness
        if !readiness.failedAreas.isEmpty {
            let sourceName = readiness.failedAreas.count == 1
                ? readiness.failedAreas.first.flatMap(localizedAreaName)
                : nil
            return .issue(sourceName: sourceName)
        }
        if phase == .loading || !readiness.loadingAreas.isEmpty { return .checking }
        // The bridge also timestamps failed callbacks. It cannot certify data freshness.
        return readiness.updatedAt == nil ? .unconfirmed : .noReportedIssues
    }

    private var failedDetail: String {
        let areas = localizedAreaNames(store.readiness.failedAreas)
        guard !areas.isEmpty else {
            return L10n("AdminCommandCenter_Offline_Detail")
        }
        return String(format: L10n("AdminCommandCenter_Degraded_Format"), localizedList(areas))
    }

    private func feedTimeText(formatKey: String) -> String {
        guard let updatedAt = store.readiness.updatedAt else {
            return L10n("AdminCommandCenter_NotConfirmed")
        }
        let style = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale)
        let checked = updatedAt.formatted(style)
        return String(format: L10n(formatKey), "\u{2068}\(checked)\u{2069}")
    }

    private func localizedAreaNames(_ areas: [String]) -> [String] {
        areas.map { localizedAreaName($0) ?? $0 }
    }

    private func localizedAreaName(_ area: String) -> String? {
        let orbitKey = "AdminCommandOrbit_Area_\(area)"
        let orbitValue = L10n(orbitKey)
        if !orbitValue.isEmpty && orbitValue != orbitKey { return orbitValue }
        let commandKey = "CommandCenter_Area_\(area)"
        let commandValue = L10n(commandKey)
        return commandValue.isEmpty || commandValue == commandKey ? nil : commandValue
    }

    private func localizedList(_ values: [String]) -> String {
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: values) ?? values.joined(separator: ", ")
    }

    private func L10n(_ key: String) -> String {
        Language.get(key, alter: nil)
    }

    private func route(_ tag: String) {
        guard !tag.isEmpty else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        store.onRoute?(tag)
    }

    private func refresh() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        store.onRefresh?()
    }

}

// MARK: - ORION Quick Navigation

/// Tactile spring-feedback press style for NextGen Sovereign navigation elements.
private struct NextGenSideNavPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1.0)
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// ORION Quick Navigation: readable destinations, account context, and app controls.
/// This private view delegates every action to the existing dashboard callbacks.
private struct AdminNextGenSidePanelNav: View {
    @Binding var isPresented: Bool

    let displayName: String
    let avatarURL: String
    let roleName: String
    let capabilityText: String
    let branchName: String
    let canSwitchBranch: Bool
    let readinessText: String
    fileprivate let readinessTone: AdminCommandTone
    let liveSystemModel: CommandPriorityQueue?
    let currentLocaleCode: String
    var isRegular: Bool = false
    var safeAreaInsets: EdgeInsets = EdgeInsets()

    let onAccount: () -> Void
    let onRefresh: () -> Void
    let onLanguage: () -> Void
    let onLogout: () -> Void
    let onSelectBranch: () -> Void
    let onReadinessTap: (() -> Void)?
    let onLiveSystemPrimary: (AdminCommandOrbitSignal) -> Void
    let onRoute: (String) -> Void

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @GestureState private var dragTranslation: CGFloat = 0
    @State private var refreshRotation = 0.0
    @AccessibilityFocusState private var isTitleFocused: Bool

    private struct QuickRoute: Identifiable, Sendable {
        let id: String
        let symbol: String
        let titleKey: String
        let detailKey: String
    }

    // Route identifiers and callbacks remain owned by the dashboard controller.
    private static let quickRoutes: [QuickRoute] = [
        .init(id: "accessories", symbol: "shippingbox", titleKey: "Admin_SideNav_Inventory_Title", detailKey: "Admin_SideNav_Inventory_Detail"),
        .init(id: "pos", symbol: "cart", titleKey: "Admin_SideNav_POS_Title", detailKey: "Admin_SideNav_POS_Detail"),
        .init(id: "fulfillment", symbol: "truck.box", titleKey: "Admin_SideNav_Orders_Title", detailKey: "Admin_SideNav_Orders_Detail"),
        .init(id: "staffManagement", symbol: "person.2", titleKey: "Admin_SideNav_Staff_Title", detailKey: "Admin_SideNav_Staff_Detail"),
        .init(id: "accounting", symbol: "chart.pie", titleKey: "Admin_SideNav_Accounting_Title", detailKey: "Admin_SideNav_Accounting_Detail"),
        .init(id: "settings", symbol: "gearshape", titleKey: "Admin_SideNav_Settings_Title", detailKey: "Admin_SideNav_Settings_Detail")
    ]

    private var isRTL: Bool { layoutDirection == .rightToLeft }
    private var contentInset: CGFloat { isRegular ? 24 : 20 }

    private var operatorName: String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? localized("StaffUser_DefaultName") : name
    }

    private var monogram: String {
        let initials = displayName.split(whereSeparator: \.isWhitespace)
            .prefix(2).compactMap(\.first).map(String.init).joined()
        return initials.isEmpty ? "PP" : initials.uppercased()
    }

    private var windowSafeAreaInsets: UIEdgeInsets {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?.safeAreaInsets ?? .zero
    }

    private var activeOffset: CGFloat {
        isRTL ? min(0, dragTranslation) : max(0, dragTranslation)
    }

    private var targetLanguage: String {
        localized(currentLocaleCode == "ar" ? "Admin_SideNav_LanguageEnglish" : "Admin_SideNav_LanguageArabic")
    }

    private var routeCount: String {
        let locale = Locale(identifier: currentLocaleCode == "ar" ? "ar_QA" : "en_QA")
        let count = Self.quickRoutes.count.formatted(.number.locale(locale))
        return String(format: localized("Admin_SideNav_RoutesCount"), count)
    }

    private var appVersion: String? {
        guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !version.isEmpty, !build.isEmpty else { return nil }
        return String(format: localized("Admin_SideNav_Version_Format"), version, build)
    }

    var body: some View {
        VStack(spacing: 0) {
            panelHeader

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    identityContext
                    if let liveSystemModel {
                        CommandPriorityDisclosure(queue: liveSystemModel) { signal in
                            dismiss()
                            onLiveSystemPrimary(signal)
                        }
                    }
                    quickRoutesDeck
                    controlsDeck
                    logoutButton
                    footer
                }
                .padding(.horizontal, contentInset)
                .padding(.top, 4)
                .padding(.bottom, max(safeAreaInsets.bottom, windowSafeAreaInsets.bottom) + 24)
            }
        }
        .frame(maxHeight: .infinity)
        .background(AdminSurface.surface.ignoresSafeArea())
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(AdminSurface.hairline.opacity(0.7))
                .frame(width: 1)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.24 : 0.10),
                radius: 24, x: isRTL ? 8 : -8, y: 0)
        .offset(x: activeOffset)
        .simultaneousGesture(dismissGesture)
        .onAppear { isTitleFocused = true }
    }

    // Only an outward, predominantly horizontal drag dismisses the drawer.
    // Simultaneous recognition leaves vertical scrolling available to the content.
    private var dismissGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .updating($dragTranslation) { value, state, _ in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.3 else { return }
                let outward = isRTL ? -value.translation.width : value.translation.width
                guard outward > 0 else { return }
                state = value.translation.width
            }
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.3 else { return }
                let outward = isRTL ? -value.translation.width : value.translation.width
                let predicted = isRTL ? -value.predictedEndTranslation.width : value.predictedEndTranslation.width
                if outward > 60 || (outward > 16 && predicted > 120) {
                    dismiss()
                }
            }
    }

    private var panelHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(localized("Admin_SideNav_Title"))
                    .font(PPBrandFont.bold(size: 22, relativeTo: .title2))
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isTitleFocused)
                    .accessibilityIdentifier("admin.sidepanel.title")

                Text(localized("Admin_SideNav_Subtitle"))
                    .font(PPBrandFont.medium(size: 13, relativeTo: .subheadline))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AdminSurface.primaryText)
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.control, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(NextGenSideNavPressStyle())
            .accessibilityLabel(localized("Close"))
            .accessibilityIdentifier("admin.sidepanel.close")
        }
        .padding(.horizontal, contentInset)
        .padding(.top, max(safeAreaInsets.top, windowSafeAreaInsets.top) + 12)
        .padding(.bottom, 20)
    }

    private var identityContext: some View {
        VStack(spacing: 0) {
            Button {
                dismiss()
                onAccount()
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    AdminRemoteImage(
                        url: URL(string: avatarURL),
                        contentMode: .fill,
                        targetSize: CGSize(width: 48, height: 48)
                    ) {
                        ZStack {
                            AdminSurface.primary.opacity(0.10)
                            Text(monogram)
                                .font(PPBrandFont.bold(size: 18, relativeTo: .headline))
                                .foregroundStyle(AdminSurface.primary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(width: 48, height: 48)
                    .clipShape(Circle())
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(operatorName)
                            .font(PPBrandFont.bold(size: 17, relativeTo: .headline))
                            .foregroundStyle(AdminSurface.primaryText)
                        if !roleName.isEmpty {
                            Text(roleName)
                                .font(PPBrandFont.medium(size: 13, relativeTo: .subheadline))
                                .foregroundStyle(AdminSurface.secondaryText)
                        }
                        if !capabilityText.isEmpty {
                            Text(capabilityText)
                                .font(PPBrandFont.medium(size: 12, relativeTo: .caption))
                                .foregroundStyle(AdminSurface.secondaryText)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    chevron
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(NextGenSideNavPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint(localized("AdminCommandCenter_AccountHint"))
            .accessibilityIdentifier("admin.sidepanel.account")

            insetDivider

            Button {
                guard canSwitchBranch else { return }
                dismiss()
                onSelectBranch()
            } label: {
                HStack(spacing: 12) {
                    symbolWell("storefront")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(localized("AdminCommandCenter_Header_BranchScope"))
                            .font(PPBrandFont.medium(size: 12, relativeTo: .caption))
                            .foregroundStyle(AdminSurface.secondaryText)
                        Text(branchName)
                            .font(PPBrandFont.bold(size: 15, relativeTo: .subheadline))
                            .foregroundStyle(AdminSurface.primaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                    if canSwitchBranch { chevron }
                }
                .padding(14)
                .frame(minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(NextGenSideNavPressStyle())
            .disabled(!canSwitchBranch)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("admin.sidepanel.branch")
        }
        .commandSoftSurface(radius: CommandCorner.tile, fill: AdminSurface.control, borderOpacity: 0.55)
    }

    private var quickRoutesDeck: some View {
        VStack(alignment: .leading, spacing: 10) {
            let headingLayout = dynamicTypeSize >= .xxxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            headingLayout {
                sectionHeading("Admin_SideNav_QuickRoutes")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(routeCount)
                    .font(PPBrandFont.medium(size: 12, relativeTo: .caption))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                ForEach(Self.quickRoutes.indices, id: \.self) { index in
                    routeRow(Self.quickRoutes[index])
                    if index < Self.quickRoutes.count - 1 { insetDivider }
                }
            }
            .commandSoftSurface(radius: CommandCorner.tile, fill: AdminSurface.control, borderOpacity: 0.55)
        }
    }

    private func routeRow(_ route: QuickRoute) -> some View {
        Button {
            dismiss()
            onRoute(route.id)
        } label: {
            HStack(spacing: 12) {
                symbolWell(route.symbol)
                VStack(alignment: .leading, spacing: 3) {
                    Text(localized(route.titleKey))
                        .font(PPBrandFont.bold(size: 16, relativeTo: .body))
                        .foregroundStyle(AdminSurface.primaryText)
                    Text(localized(route.detailKey))
                        .font(PPBrandFont.medium(size: 13, relativeTo: .caption))
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
                chevron
            }
            .padding(14)
            .frame(minHeight: 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(NextGenSideNavPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("admin.sidepanel.route.\(route.id)")
    }

    private var controlsDeck: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("Admin_SideNav_Utilities")

            VStack(spacing: 0) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onLanguage()
                } label: {
                    controlLabel(symbol: "globe",
                                 title: localized("Admin_SideNav_Language"),
                                 detail: targetLanguage)
                }
                .buttonStyle(NextGenSideNavPressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("admin.sidepanel.language")

                insetDivider

                Button {
                    if !reduceMotion {
                        withAnimation(.linear(duration: 0.45)) { refreshRotation += 360 }
                    }
                    onRefresh()
                } label: {
                    controlLabel(symbol: "arrow.clockwise",
                                 title: localized("Refresh"),
                                 detail: localized("Admin_SideNav_RefreshSubtitle"),
                                 rotation: refreshRotation)
                }
                .buttonStyle(NextGenSideNavPressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("admin.sidepanel.refresh")

                insetDivider

                if let onReadinessTap {
                    Button {
                        dismiss()
                        onReadinessTap()
                    } label: {
                        readinessLabel
                    }
                    .buttonStyle(NextGenSideNavPressStyle())
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("admin.sidepanel.readiness")
                } else {
                    readinessLabel
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("admin.sidepanel.readiness")
                }
            }
            .commandSoftSurface(radius: CommandCorner.tile, fill: AdminSurface.control, borderOpacity: 0.55)
        }
    }

    private func controlLabel(symbol: String, title: String, detail: String, rotation: Double = 0) -> some View {
        HStack(spacing: 12) {
            symbolWell(symbol, rotation: rotation)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(PPBrandFont.bold(size: 15, relativeTo: .subheadline))
                    .foregroundStyle(AdminSurface.primaryText)
                Text(detail)
                    .font(PPBrandFont.medium(size: 13, relativeTo: .caption))
                    .foregroundStyle(AdminSurface.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }

    private var readinessLabel: some View {
        HStack(alignment: .center, spacing: 12) {
            Circle()
                .fill(readinessTone.accent)
                .frame(width: 8, height: 8)
                .frame(width: 36, height: 36)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(localized("Admin_SideNav_SystemHealth"))
                    .font(PPBrandFont.bold(size: 15, relativeTo: .subheadline))
                    .foregroundStyle(AdminSurface.primaryText)
                Text(readinessText)
                    .font(PPBrandFont.medium(size: 13, relativeTo: .caption))
                    .foregroundStyle(AdminSurface.secondaryText)
                if onReadinessTap != nil {
                    Text(localized("Admin_Diagnostic_Action"))
                        .font(PPBrandFont.bold(size: 13, relativeTo: .caption))
                        .foregroundStyle(AdminSurface.primary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            if onReadinessTap != nil { chevron }
        }
        .padding(14)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }

    private var logoutButton: some View {
        Button(role: .destructive) {
            dismiss()
            onLogout()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color(uiColor: .systemRed))
                    .frame(width: 36, height: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(localized("Logout"))
                        .font(PPBrandFont.bold(size: 15, relativeTo: .subheadline))
                        .foregroundStyle(Color(uiColor: .systemRed))
                    Text(localized("Settings_Logout_Subtitle"))
                        .font(PPBrandFont.medium(size: 13, relativeTo: .caption))
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(NextGenSideNavPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("admin.sidepanel.logout")
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(localized("Admin_SideNav_Footer"))
                .font(PPBrandFont.bold(size: 12, relativeTo: .caption))
            if let appVersion {
                Text(appVersion)
                    .font(PPBrandFont.medium(size: 11, relativeTo: .caption2))
            }
        }
        .foregroundStyle(AdminSurface.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
    }

    private func sectionHeading(_ key: String) -> some View {
        Text(localized(key))
            .font(PPBrandFont.bold(size: 14, relativeTo: .subheadline))
            .foregroundStyle(AdminSurface.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func symbolWell(_ symbol: String, rotation: Double = 0) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(AdminSurface.primary)
            .rotationEffect(.degrees(reduceMotion ? 0 : rotation))
            .frame(width: 36, height: 36)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
            .accessibilityHidden(true)
    }

    private var chevron: some View {
        Image(systemName: isRTL ? "chevron.left" : "chevron.right")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(AdminSurface.secondaryText.opacity(0.7))
            .accessibilityHidden(true)
    }

    private var insetDivider: some View {
        Rectangle()
            .fill(AdminSurface.hairline.opacity(0.65))
            .frame(height: 1 / UIScreen.main.scale)
            .padding(.horizontal, 14)
            .accessibilityHidden(true)
    }

    private func localized(_ key: String) -> String {
        Language.get(key, alter: nil)
    }

    private func dismiss() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) {
            isPresented = false
        }
    }
}

// MARK: - Home header

/// Source readiness and the urgency of operational work are independent.
private enum CommandHeaderSourceStatus: Equatable {
    case connecting
    case checking
    case unconfirmed
    case noReportedIssues
    case restricted
    case issue(sourceName: String?)

    var title: String {
        let key: String
        switch self {
        case .connecting: key = "AdminCommandCenter_Connecting"
        case .checking: key = "AdminCommandCenter_LoadingSources"
        case .unconfirmed: key = "AdminCommandCenter_Header_Unconfirmed"
        case .noReportedIssues: key = "AdminCommandCenter_Header_NoSourceErrors"
        case .restricted: key = "CommandCenter_Access_Denied_Title"
        case .issue(let sourceName):
            if let sourceName {
                return String(format: Language.get("AdminCommandCenter_Header_SourceFailed_Format", alter: nil), sourceName)
            }
            key = "AdminCommandCenter_Header_SourcesFailed"
        }
        return Language.get(key, alter: nil)
    }

    var symbol: String {
        switch self {
        case .connecting: return "ellipsis.circle"
        case .checking: return "arrow.triangle.2.circlepath"
        case .unconfirmed: return "minus.circle"
        case .noReportedIssues: return "checkmark.circle"
        case .restricted: return "lock"
        case .issue: return "exclamationmark.circle.fill"
        }
    }

    var tone: AdminCommandTone {
        switch self {
        case .issue: return .elevated
        case .connecting, .checking: return .info
        case .restricted, .unconfirmed: return .muted
        case .noReportedIssues: return .stable
        }
    }

    var showsRecovery: Bool {
        if case .issue = self { return true }
        return false
    }
}

private struct CommandCenterChrome: View {
    let branchName: String
    let branchCode: String
    let canSwitchBranch: Bool
    let displayName: String
    let avatarURL: String
    let roleName: String
    let accountDetail: String
    let sourceStatus: CommandHeaderSourceStatus
    let isRegular: Bool
    var tabletHome = false
    let onSelectBranch: () -> Void
    let onReviewSources: () -> Void
    let onAccount: () -> Void
    let onOpenSidePanel: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .footnote) private var avatarDiameter: CGFloat = 32

    private var ruleWidth: CGFloat {
        (contrast == .increased ? 2 : 1) / max(displayScale, 1)
    }

    private var secondaryInk: Color {
        contrast == .increased ? AdminSurface.primaryText : AdminSurface.secondaryText
    }

    private var actionInk: Color {
        contrast == .increased ? AdminSurface.primaryText : Color(uiColor: .ppAccentText)
    }

    // The standard warning orange needs a darker foreground on a pale surface.
    private var warningInk: Color {
        if contrast == .increased { return AdminSurface.primaryText }
        return colorScheme == .dark ? AdminSurface.amber : Color(red: 0.57, green: 0.31, blue: 0.075)
    }

    var body: some View {
        Group {
            if tabletHome && typeSize < .xxLarge {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        branchControl.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 12)
                        sourceControl
                            .fixedSize(horizontal: true, vertical: false)
                            .accessibilitySortPriority(3)
                        Divider().frame(height: 30).accessibilityHidden(true)
                        accountControl.fixedSize(horizontal: true, vertical: false)
                        moreButton
                    }
                    compactHeader
                }
            } else {
                compactHeader
            }
        }
        .padding(.top, 3)
        .padding(.bottom, 4)
        .overlay(alignment: .bottom) {
            Rectangle().fill(AdminSurface.hairline)
                .frame(height: ruleWidth)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("admin.command.header")
    }

    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            branchControl
            if typeSize >= .xxLarge {
                stackedDetails
            } else {
                // Keep the status intact when longer names or translations need their own row.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        accountControl.fixedSize()
                        detailDivider(height: 24)
                        sourceControl.accessibilitySortPriority(1.5)
                        detailDivider(height: 20)
                        moreButton
                    }
                    stackedDetails
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detailDivider(height: CGFloat) -> some View {
        Rectangle().fill(AdminSurface.hairline)
            .frame(width: ruleWidth, height: height)
            .accessibilityHidden(true)
    }

    private var stackedDetails: some View {
        VStack(alignment: .leading, spacing: 0) {
            sourceControl.accessibilitySortPriority(3)
            HStack(spacing: 12) {
                accountControl
                Spacer(minLength: 0)
                moreButton
            }
        }
    }

    // Only present the switch action for staff who have a choice of branches.
    private var branchControl: some View {
        let surface = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Group {
            if canSwitchBranch {
                Button {
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                    onSelectBranch()
                } label: {
                    branchHeading
                        .padding(.leading, 10)
                        .padding(.trailing, 13)
                        .padding(.vertical, 8)
                        .background(AdminSurface.control, in: surface)
                        .overlay {
                            surface.strokeBorder(contrast == .increased ? secondaryInk : AdminSurface.hairline,
                                                 lineWidth: ruleWidth)
                                .accessibilityHidden(true)
                        }
                        .contentShape(surface)
                }
                .buttonStyle(CommandHeaderPressStyle())
            } else {
                branchHeading.accessibilityElement(children: .ignore)
            }
        }
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(Language.get(canSwitchBranch ? "BranchContext_Switcher_Title" : "AdminCommandCenter_Header_WorkingBranch", alter: nil))
        .accessibilityValue(branchVoiceValue)
        .accessibilityIdentifier(isRegular ? "admin.command.header.branch.ipad" : "admin.command.header.branch")
        .accessibilitySortPriority(4)
    }

    private var visibleBranchCode: String? {
        let code = branchCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, code.caseInsensitiveCompare(branchName) != .orderedSame else { return nil }
        return code
    }

    private var branchVoiceValue: String {
        guard let code = visibleBranchCode else { return branchName }
        return "\(branchName). \(Language.get("Branches_Code", alter: nil)) \u{2066}\(code)\u{2069}"
    }

    private var branchHeading: some View {
        let layout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 11))
        return layout {
            HStack(spacing: 11) {
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "storefront")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(actionInk)
                        .frame(width: 40, height: 40)
                        .background(Color(uiColor: .ppSoftRose), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .accessibilityHidden(true)
                }
                branchIdentity
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if canSwitchBranch {
                HStack(spacing: 5) {
                    Text(Language.get("AdminCommandCenter_Header_Switch", alter: nil))
                        .font(PPBrandFont.bold(size: 16, relativeTo: .subheadline))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(.subheadline).weight(.bold))
                }
                .foregroundStyle(actionInk)
                .fixedSize()
                .accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private var branchIdentity: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: branchName)
                .font(PPBrandFont.bold(size: isRegular ? 30 : 23, relativeTo: .title2))
                .foregroundStyle(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: branchName)

            let captionLayout = typeSize >= .xxxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            captionLayout {
                Text(Language.get("AdminCommandCenter_Header_WorkingBranch", alter: nil))
                    .font(AdminType.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(secondaryInk)
                    .layoutPriority(1)

                if let code = visibleBranchCode {
                    Text(verbatim: code)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(secondaryInk)
                        .environment(\.layoutDirection, .leftToRight)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private var sourceControl: some View {
        Group {
            if sourceStatus.showsRecovery {
                Button(action: onReviewSources) { sourceLabel }
                    .buttonStyle(CommandHeaderPressStyle())
                    .accessibilityHint(Language.get("AdminCommandCenter_SourceIssue_TapHint", alter: nil))
            } else {
                sourceLabel.accessibilityElement(children: .combine)
            }
        }
        .accessibilityLabel(sourceStatus.title)
        .accessibilityIdentifier(isRegular ? "admin.command.header.readiness.ipad" : "admin.command.header.readiness")
    }

    private var sourceLabel: some View {
        HStack(spacing: 5) {
            Image(systemName: sourceStatus.symbol)
                .font(.system(.footnote).weight(.semibold))
                .foregroundStyle(sourceStatus.showsRecovery ? warningInk : secondaryInk)
                .accessibilityHidden(true)

            Text(verbatim: sourceStatus.title)
                .font(PPBrandFont.medium(size: 14, relativeTo: .subheadline))
                .foregroundStyle(sourceStatus.showsRecovery ? AdminSurface.primaryText : secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)

            if sourceStatus.showsRecovery {
                Image(systemName: "chevron.forward")
                    .font(.system(.caption2).weight(.bold))
                    .foregroundStyle(secondaryInk)
                    .accessibilityHidden(true)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: sourceStatus)
    }

    private var accountTitle: String {
        displayName.isEmpty ? Language.get("Account_Section", alter: nil) : displayName
    }

    private var accountControl: some View {
        Button(action: onAccount) {
            HStack(spacing: 8) {
                accountAvatar.accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: accountTitle)
                        .font(PPBrandFont.bold(size: 17, relativeTo: .subheadline))
                        .foregroundStyle(AdminSurface.primaryText)
                    if !roleName.isEmpty && roleName != accountTitle {
                        Text(verbatim: roleName)
                            .font(PPBrandFont.regular(size: 13, relativeTo: .caption))
                            .foregroundStyle(secondaryInk)
                    }
                }
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(CommandHeaderPressStyle())
        .accessibilityLabel(accountTitle)
        .accessibilityValue(accountDetail)
        .accessibilityHint(Language.get("AdminCommandCenter_AccountHint", alter: nil))
        .accessibilityIdentifier(isRegular ? "admin.command.header.account.ipad" : "admin.command.header.account")
        .accessibilitySortPriority(2)
    }

    @ViewBuilder
    private var accountAvatar: some View {
        let width = min(avatarDiameter, 42)
        let stroke = contrast == .increased ? secondaryInk : AdminSurface.hairline
        if tabletHome && isRegular {
            let height = width * 1.20
            let outline = StaffTagShape()
            ZStack(alignment: .top) {
                outline.fill(Color(uiColor: .ppSoftRose))
                accountPhoto(width: width, height: height - 8)
                    .padding(.top, 8)
                Circle()
                    .fill(AdminSurface.background)
                    .overlay(Circle().strokeBorder(actionInk, lineWidth: 0.8))
                    .frame(width: 4.5, height: 4.5)
                    .padding(.top, 2.5)
            }
            .frame(width: width, height: height)
            .clipShape(outline)
            .overlay(outline.stroke(stroke, lineWidth: 1))
        } else {
            accountPhoto(width: width, height: width)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(stroke, lineWidth: 0.7))
        }
    }

    private func accountPhoto(width: CGFloat, height: CGFloat) -> some View {
        let initials = displayName.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined()
        return AdminRemoteImage(url: resolvedAvatarURL, contentMode: .fill,
                                targetSize: CGSize(width: width, height: height)) {
            ZStack {
                Color(uiColor: .ppSoftRose)
                if initials.isEmpty {
                    Image(systemName: "person.fill").font(.footnote)
                } else {
                    Text(verbatim: initials.uppercased())
                        .font(PPBrandFont.bold(size: 14, relativeTo: .footnote))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .foregroundStyle(actionInk)
        }
        .frame(width: width, height: height)
        .clipped()
    }

    private var resolvedAvatarURL: URL? {
        if let url = AdminRemoteImageCache.sanitizeURL(from: avatarURL) { return url }
        guard let signedIn = Auth.auth().currentUser else { return nil }

        if let user = UserManager.shared().currentUser, user.uid == signedIn.uid {
            for candidate in [user.photoURL, user.userImageUrl?.absoluteString, user.userImageName] {
                if let url = AdminRemoteImageCache.sanitizeURL(from: candidate) { return url }
            }
        }
        if let staff = PPStaffAuth.shared().cachedCurrentStaff, staff.uid == signedIn.uid,
           let url = AdminRemoteImageCache.sanitizeURL(from: staff.photoURL) { return url }
        return signedIn.photoURL
    }

    private var moreButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onOpenSidePanel()
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(.body, design: .rounded).weight(.bold))
                .foregroundStyle(AdminSurface.primaryText)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(CommandHeaderPressStyle())
        .accessibilityLabel(Language.get("CommandCenter_Tab_More", alter: nil))
        .accessibilityIdentifier("admin.command.header.more")
        .accessibilitySortPriority(1)
    }
}

/// Shoulder and eyelet proportions of a small collar tag, sized in local coordinates.
private struct StaffTagShape: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        var path = Path()
        path.move(to: point(0.37, 0))
        path.addLine(to: point(0.63, 0))
        path.addQuadCurve(to: point(0.72, 0.04), control: point(0.69, 0))
        path.addLine(to: point(0.96, 0.23))
        path.addQuadCurve(to: point(1, 0.32), control: point(1, 0.26))
        path.addLine(to: point(1, 0.78))
        path.addQuadCurve(to: point(0.74, 1), control: point(1, 1))
        path.addLine(to: point(0.26, 1))
        path.addQuadCurve(to: point(0, 0.78), control: point(0, 1))
        path.addLine(to: point(0, 0.32))
        path.addQuadCurve(to: point(0.04, 0.23), control: point(0, 0.26))
        path.addLine(to: point(0.28, 0.04))
        path.addQuadCurve(to: point(0.37, 0), control: point(0.31, 0))
        path.closeSubpath()
        return path
    }
}

/// Ultra-premium, tactile, and minimal press interaction for Command Center cards.
/// Delivers high-precision spatial depth, micro-depression (scale ~0.982),
/// subtle atmospheric opacity adjustment (0.94), and high-frequency spring physics.
private struct CommandCardPressStyle: ButtonStyle {
    var scale: CGFloat = 0.982
    var pressedOpacity: CGFloat = 0.94
    var cornerRadius: CGFloat = CommandCorner.container

    func makeBody(configuration: Configuration) -> some View {
        let animatesScale = UIDevice.current.userInterfaceIdiom != .pad
        return configuration.label
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .scaleEffect(configuration.isPressed && animatesScale ? scale : 1.0)
            .opacity(configuration.isPressed ? pressedOpacity : 1.0)
            .animation(animatesScale ? (configuration.isPressed ? .easeOut(duration: 0.08) : .spring(response: 0.28, dampingFraction: 0.72)) : nil, value: configuration.isPressed)
    }
}

/// Immediate press acknowledgement, with no extra motion or request state.
/// Native Menu/sheet presentations keep their system accessibility behavior.
private struct CommandHeaderPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .transaction { transaction in
                transaction.animation = nil
            }
    }
}

private struct CommandStatusLine: View {
    let text: String
    let tone: AdminCommandTone
    let action: (() -> Void)?

    @ViewBuilder
    var body: some View {
        if let action {
            Button(action: action) {
                statusContent
                    .frame(minHeight: AdminTouchTarget.minimum)
                    .contentShape(Rectangle())
            }
            .buttonStyle(CommandPressStyle())
            .accessibilityHint(Language.get("AdminCommandCenter_SourceIssue_TapHint", alter: nil))
        } else {
            statusContent
                .frame(minHeight: 24)
        }
    }

    private var statusContent: some View {
        HStack(spacing: 8) {
            Image(systemName: tone.symbol)
                .font(.system(size: 12, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tone.accent)
                .accessibilityHidden(true)
            Text(text)
                .font(AdminType.captionBold)
                .foregroundStyle(tone.color)
                .lineLimit(2)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CommandSourceIssueSheet: View {
    let sourceNames: [String]
    let detail: String
    let updatedText: String
    let onRetry: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: AdminSpacing.lg) {
                header

                Text(Language.get("AdminCommandCenter_SourceIssue_SheetDetail", alter: nil))
                    .font(AdminType.callout)
                    .foregroundStyle(AdminCommandInk.secondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: AdminSpacing.md) {
                    Text(Language.get("AdminCommandCenter_SourceIssue_AffectedSources", alter: nil))
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminCommandInk.secondary)

                    ForEach(sourceNames, id: \.self) { sourceName in
                        HStack(spacing: AdminSpacing.md) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AdminCommandTone.elevated.accent)
                                .accessibilityHidden(true)
                            Text(sourceName)
                                .font(AdminType.headline)
                                .foregroundStyle(AdminSurface.primaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(minHeight: AdminTouchTarget.minimum)
                    }

                    Divider()

                    Text(detail)
                        .font(AdminType.subheadline)
                        .foregroundStyle(AdminCommandInk.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(updatedText)
                        .font(AdminType.caption1)
                        .foregroundStyle(AdminCommandInk.tertiary)
                }
                .padding(AdminSpacing.base)
                .background(
                    RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                        .fill(AdminSurface.control)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                        .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.5), lineWidth: 0.75)
                )

                Button {
                    dismiss()
                    onRetry()
                } label: {
                    Label(
                        Language.get("AdminCommandCenter_Retry", alter: nil),
                        systemImage: "arrow.clockwise"
                    )
                    .font(AdminType.headline)
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.comfortable)
                    .background(
                        RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                            .fill(AdminSurface.primary)
                    )
                }
                .buttonStyle(CommandPressStyle())
                .accessibilityHint(Language.get("AdminCommandOrbit_Refresh_Hint", alter: nil))
            }
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.top, AdminSpacing.lg)
            .padding(.bottom, AdminSpacing.xl)
        }
        .background(AdminSurface.background.ignoresSafeArea())
    }

    private var header: some View {
        HStack(alignment: .center, spacing: AdminSpacing.md) {
            ZStack {
                Circle()
                    .fill(AdminCommandTone.elevated.softFill)
                Image(systemName: AdminCommandTone.elevated.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(AdminCommandTone.elevated.accent)
                    .accessibilityHidden(true)
            }
            .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)

            Text(Language.get("AdminCommandCenter_SourceIssue_SheetTitle", alter: nil))
                .font(AdminType.title3)
                .foregroundStyle(AdminSurface.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(AdminSurface.primaryText)
                    .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                    .background(AdminSurface.control, in: Circle())
            }
            .buttonStyle(CommandPressStyle())
            .accessibilityLabel(Language.get("Close", alter: nil))
        }
    }
}

// MARK: - Branch priorities

/// A single decision followed by the remaining actionable routes. Request
/// titles already include localized quantities from the dashboard. There is
/// no meaningful grand total across payments, orders, deliveries and stock.
private enum CommandPulseFilter: String, CaseIterable, Identifiable {
    case all
    case critical
    case elevated
    case watch

    var id: String { rawValue }

    var localizationKey: String {
        switch self {
        case .all: return "AdminCommandCenter_Pulse_Filter_All"
        case .critical: return "AdminCommandCenter_Pulse_Filter_Critical"
        case .elevated: return "AdminCommandCenter_Pulse_Filter_Elevated"
        case .watch: return "AdminCommandCenter_Pulse_Filter_Watch"
        }
    }

    var title: String { Language.get(localizationKey, alter: nil) }

    func matches(_ signal: AdminCommandOrbitSignal) -> Bool {
        switch self {
        case .all: return true
        case .critical: return signal.tier == .critical
        case .elevated: return signal.tier == .elevated
        case .watch: return signal.tier == .watch
        }
    }

    var accent: Color {
        switch self {
        case .all: return AdminSurface.primary
        case .critical: return Color(uiColor: .ppPressedAction)
        case .elevated: return Color(uiColor: .ppWarning)
        case .watch: return AdminSurface.primaryPressed
        }
    }
}

private struct CommandPriorityBoard: View {
    let queue: CommandPriorityQueue
    let tablet: Bool
    let paired: Bool
    let onOpen: (AdminCommandOrbitSignal) -> Void
    let onRetry: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedFilter: CommandPulseFilter = .all
    @Namespace private var filterSelection

    private var prefix: String { tablet ? "admin.command.home.ipad" : "admin.command.home.iphone" }
    private var isArabic: Bool { Language.currentLanguageCode() == "ar" }
    private var filteredWork: [AdminCommandOrbitSignal] {
        queue.work.filter { selectedFilter.matches($0) }
    }
    private var selectedPrimary: AdminCommandOrbitSignal? { filteredWork.first }

    private func count(for filter: CommandPulseFilter) -> Int {
        filter == .all ? queue.work.count : queue.work.filter { filter.matches($0) }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: tablet ? 18 : 14) {
            pulseHeader
            filterRail

            if let first = selectedPrimary {
                decision(first)
                    .id(first.id)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))

                if filteredWork.count > 1 {
                    sectionLabel(Language.get("AdminCommandCenter_Pulse_Next", alter: nil))
                    ForEach(filteredWork.dropFirst()) { signal in
                        Divider().overlay(AdminSurface.hairline)
                        CommandPriorityRow(signal: signal, context: queue.context(for: signal)) {
                            onOpen(signal)
                        }
                        .accessibilityIdentifier("\(prefix).priority.\(signal.id)")
                    }
                }
            } else if queue.work.isEmpty {
                standby
                if paired && queue.status == .noReportedIssues && !queue.shortcuts.isEmpty {
                    sectionLabel(Language.get("AdminCommand_Ready", alter: nil))
                    ForEach(queue.shortcuts.prefix(3)) { signal in
                        Divider().overlay(AdminSurface.hairline)
                        CommandPriorityRow(signal: signal, context: "") {
                            onOpen(signal)
                        }
                        .accessibilityIdentifier("\(prefix).shortcut.\(signal.id)")
                    }
                }
            } else {
                emptyFilterState
                    .transition(reduceMotion ? .identity : .opacity)
            }

            if let checked = queue.lastChecked, queue.status != .checking {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .accessibilityHidden(true)
                    Text(verbatim: checked)
                }
                .font(AdminType.footnote)
                .foregroundStyle(AdminCommandInk.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, tablet ? 20 : 16)
        .padding(.top, tablet ? 20 : 16)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .commandSoftSurface(radius: CommandCorner.hero)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(tablet ? "admin.command.home.ipad.situation" : "admin.command.home.iphone.situation")
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: selectedFilter)
    }

    private var pulseHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Language.get("AdminCommandCenter_Pulse_Eyebrow", alter: nil))
                    .font(AdminType.footnote.weight(.bold))
                    .tracking(isArabic ? 0 : 1.1)
                    .foregroundStyle(AdminCommandInk.secondary)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: queue.work.isEmpty ? queue.summary : Language.get("AdminCommandCenter_Pulse_Subtitle", alter: nil))
                    .font(tablet ? AdminType.title : AdminType.headline)
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Circle()
                    .fill(queue.status.tone.accent)
                    .frame(width: 7, height: 7)
                Text(verbatim: queue.status.title)
                    .font(AdminType.footnote.weight(.semibold))
                    .foregroundStyle(AdminCommandInk.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(queue.status.tone.softFill.opacity(0.72), in: Capsule())
            .accessibilityElement(children: .combine)
        }
    }

    private var filterRail: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                ForEach(CommandPulseFilter.allCases) { filter in
                    filterButton(filter)
                }
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    filterButton(.all)
                    filterButton(.critical)
                }
                HStack(spacing: 7) {
                    filterButton(.elevated)
                    filterButton(.watch)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("\(prefix).pulse.filters")
    }

    private func filterButton(_ filter: CommandPulseFilter) -> some View {
        let isSelected = selectedFilter == filter
        let value = count(for: filter)
        return Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                selectedFilter = filter
            }
        } label: {
            HStack(spacing: 7) {
                if isSelected {
                    Circle()
                        .fill(filter.accent)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                }
                Text(filter.title)
                    .font(AdminType.footnote.weight(isSelected ? .bold : .medium))
                    .lineLimit(1)
                Text(value.formatted(.number.locale(Locale(identifier: isArabic ? "ar" : "en"))))
                    .font(AdminType.footnote.weight(.bold).monospacedDigit())
                    .contentTransition(reduceMotion ? .identity : .numericText())
            }
            .foregroundStyle(isSelected ? AdminSurface.primaryText : AdminCommandInk.secondary)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background {
                if isSelected {
                    Capsule()
                        .fill(AdminSurface.control)
                        .matchedGeometryEffect(id: "command.pulse.filter", in: filterSelection)
                } else {
                    Capsule().fill(Color.clear)
                }
            }
            .overlay(Capsule().strokeBorder(isSelected ? filter.accent.opacity(0.28) : AdminSurface.hairline.opacity(0.65), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(CommandHeaderPressStyle())
        .disabled(value == 0 && !isSelected)
        .accessibilityLabel(filter.title)
        .accessibilityValue("\(value)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(prefix).pulse.filter.\(filter.rawValue)")
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(AdminType.footnote.weight(.bold))
            .foregroundStyle(AdminCommandInk.secondary)
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 2)
            .padding(.bottom, 1)
    }

    private func decision(_ signal: AdminCommandOrbitSignal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(signal.tier.tone.accent)
                    .frame(width: 4, height: 34)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: queue.context(for: signal))
                        .font(AdminType.footnote.weight(.semibold))
                        .foregroundStyle(signal.tier.tone.color)
                    Text(verbatim: signal.destination)
                        .font(AdminType.subheadline.weight(.semibold))
                        .foregroundStyle(AdminCommandInk.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if signal.count > 0 {
                    Text(signal.count.formatted(.number.locale(Locale(identifier: isArabic ? "ar" : "en"))))
                        .font(AdminType.title.monospacedDigit())
                        .foregroundStyle(signal.tier.tone.color)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        .accessibilityLabel(Language.get("AdminCommandCenter_Pulse_Count", alter: nil))
                        .accessibilityValue("\(signal.count)")
                } else {
                    Image(systemName: signal.tier.tone.symbol)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(signal.tier.tone.color)
                        .accessibilityHidden(true)
                }
            }

            Text(verbatim: signal.title.isEmpty ? signal.destination : signal.title)
                .font(tablet ? AdminType.title : AdminCommandTypography.decisionTitle)
                .foregroundStyle(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(reduceMotion ? .identity : .opacity)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("\(prefix).decision")

            if !signal.detail.isEmpty {
                Text(verbatim: signal.detail)
                    .font(AdminType.callout)
                    .foregroundStyle(AdminCommandInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button { onOpen(signal) } label: {
                HStack(spacing: 10) {
                    Text(verbatim: signal.actionLabel)
                        .font(AdminType.headline)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: "arrow.forward")
                            .font(.system(.body).weight(.semibold))
                            .flipsForRightToLeftLayoutDirection(true)
                            .accessibilityHidden(true)
                    }
                }
                .foregroundStyle(Color.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: AdminCommandMetric.minimumActionHeight)
                .background(signal.tier.tone.actionFill, in: RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(CommandHeaderPressStyle())
            .accessibilityIdentifier(tablet ? "admin.command.home.ipad.primaryAction" : "admin.command.home.iphone.primaryAction")
        }
        .padding(14)
        .background(AdminSurface.control.opacity(0.48), in: RoundedRectangle(cornerRadius: CommandCorner.container, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: CommandCorner.container, style: .continuous)
                .strokeBorder(signal.tier.tone.accent.opacity(0.24), lineWidth: 1)
        }
    }

    private var emptyFilterState: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Language.get("AdminCommandCenter_Pulse_EmptyTitle", alter: nil))
                .font(AdminType.headline)
                .foregroundStyle(AdminSurface.primaryText)
            Text(Language.get("AdminCommandCenter_Pulse_EmptyDetail", alter: nil))
                .font(AdminType.subheadline)
                .foregroundStyle(AdminCommandInk.secondary)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var standby: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            if queue.status == .checking || queue.status == .connecting {
                ProgressView().accessibilityHidden(true)
            } else {
                Image(systemName: queue.status.symbol)
                    .font(.system(.title3).weight(.medium))
                    .foregroundStyle(AdminCommandInk.secondary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: queue.summary)
                    .font(AdminType.headline)
                    .foregroundStyle(AdminSurface.primaryText)
                if let checked = queue.lastChecked, queue.status != .checking {
                    Text(verbatim: checked)
                        .font(AdminType.subheadline)
                        .foregroundStyle(AdminSurface.secondaryText)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if queue.status.showsRecovery || queue.status == .unconfirmed {
                Button(action: onRetry) {
                    Text(Language.get("AdminCommandCenter_Retry", alter: nil))
                        .font(AdminType.headline)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .frame(minWidth: 48, minHeight: 48)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
                }
                .accessibilityLabel(Language.get("AdminCommandCenter_Retry", alter: nil))
                .buttonStyle(CommandHeaderPressStyle())
            }
        }
    }
}

private struct CommandPriorityRow: View {
    let signal: AdminCommandOrbitSignal
    let context: String
    let onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let labelLayout = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return Button(action: onOpen) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    labelLayout {
                        Text(verbatim: signal.destination)
                            .font(AdminType.headline)
                            .foregroundStyle(AdminSurface.primaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if signal.isAttentionBearing {
                            Text(verbatim: context)
                                .font(AdminType.footnote)
                                .foregroundStyle(AdminCommandInk.secondary)
                        }
                    }
                    if !signal.title.isEmpty && signal.title != signal.destination {
                        Text(verbatim: signal.title)
                            .font(AdminType.callout)
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                Image(systemName: "chevron.forward")
                    .font(.system(.footnote).weight(.semibold))
                    .foregroundStyle(AdminCommandInk.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(CommandHeaderPressStyle())
        .accessibilityLabel(signal.actionLabel)
        .accessibilityValue([signal.title == signal.destination ? "" : signal.title, context]
            .filter { !$0.isEmpty }.joined(separator: ". "))
    }
}

/// Same branch snapshot as the home board, with ready shortcuts available
/// separately in navigation. Expansion is local and owns no subscriptions.
private struct CommandPriorityDisclosure: View {
    let queue: CommandPriorityQueue
    let onOpen: (AdminCommandOrbitSignal) -> Void
    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Language.get("CommandCenter_Tab_Command", alter: nil))
                            .font(AdminType.headline)
                            .foregroundStyle(AdminSurface.primaryText)
                        Text(verbatim: isExpanded ? queue.status.title : queue.summary)
                            .font(AdminType.subheadline)
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(.footnote).weight(.semibold))
                        .foregroundStyle(AdminCommandInk.secondary)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 10)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(NextGenSideNavPressStyle())
            .accessibilityHint(Language.get(isExpanded ? "Collapse" : "Expand", alter: nil))
            .accessibilityIdentifier("admin.sidepanel.liveSystem.disclosure")
            if isExpanded {
                ForEach(queue.work + queue.shortcuts) { signal in
                    Divider()
                    CommandPriorityRow(signal: signal, context: signal.isAttentionBearing ? queue.context(for: signal) : "") {
                        onOpen(signal)
                    }
                }
                if let checked = queue.lastChecked {
                    Text(verbatim: checked)
                        .font(AdminType.footnote)
                        .foregroundStyle(AdminCommandInk.secondary)
                        .padding(.vertical, 10)
                }
            }
        }
        .padding(.horizontal, 14)
        .commandSoftSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("admin.sidepanel.liveSystem")
    }
}

// MARK: - POS Sovereign Command Console & Real-time Telemetry (Deck 1)

@MainActor
final class CommandPOSShiftTelemetryStore: ObservableObject {
    enum State: Equatable {
        case loading
        case ready
        case zero
        case error(String)
    }

    @Published private(set) var state: State = .loading
    @Published private(set) var todayReceiptsCount: Int = 0
    @Published private(set) var todaySalesTotal: Double = 0.0
    @Published private(set) var cashSalesTotal: Double = 0.0
    @Published private(set) var cardSalesTotal: Double = 0.0
    @Published private(set) var creditSalesTotal: Double = 0.0
    @Published private(set) var otherSalesTotal: Double = 0.0
    @Published private(set) var refundsCount: Int = 0
    @Published private(set) var lastFetchDate: Date? = nil
    @Published private(set) var isRefreshing: Bool = false
    @Published var needsReloadOnNextAppearance: Bool = false

    private(set) var activeBranchID: String = ""
    private var activeFetchID: UUID?

    var averageOrderValue: Double {
        todayReceiptsCount > 0 ? (todaySalesTotal / Double(todayReceiptsCount)) : 0.0
    }

    var cashRatio: CGFloat {
        guard todaySalesTotal > 0 else { return 0.0 }
        return CGFloat(min(max(cashSalesTotal / todaySalesTotal, 0.0), 1.0))
    }

    var cardRatio: CGFloat {
        guard todaySalesTotal > 0 else { return 0.0 }
        return CGFloat(min(max(cardSalesTotal / todaySalesTotal, 0.0), 1.0))
    }

    var creditRatio: CGFloat {
        guard todaySalesTotal > 0 else { return 0.0 }
        return CGFloat(min(max(creditSalesTotal / todaySalesTotal, 0.0), 1.0))
    }

    var otherRatio: CGFloat {
        guard todaySalesTotal > 0 else { return 0.0 }
        return CGFloat(min(max(otherSalesTotal / todaySalesTotal, 0.0), 1.0))
    }

    var currencySymbol: String {
        Language.isRTL() ? "ر.ق" : "QAR"
    }

    var formattedTodaySales: String {
        String(format: "%.2f %@", todaySalesTotal, currencySymbol)
    }

    var formattedCashSales: String {
        String(format: "%.2f %@", cashSalesTotal, currencySymbol)
    }

    var formattedCardSales: String {
        String(format: "%.2f %@", cardSalesTotal, currencySymbol)
    }

    var formattedCreditSales: String {
        String(format: "%.2f %@", creditSalesTotal, currencySymbol)
    }

    var formattedOtherSales: String {
        String(format: "%.2f %@", otherSalesTotal, currencySymbol)
    }

    var formattedAverageOrderValue: String {
        String(format: "%.2f %@", averageOrderValue, currencySymbol)
    }

    var relativeTimeString: String {
        guard let last = lastFetchDate else { return "" }
        let seconds = Int(Date().timeIntervalSince(last))
        if seconds < 60 {
            return Language.isRTL() ? "مُحدّث للتو" : "Updated just now"
        } else if seconds < 3600 {
            let mins = max(1, seconds / 60)
            return Language.isRTL() ? "منذ \(mins) د" : "\(mins)m ago"
        } else {
            let hours = seconds / 3600
            return Language.isRTL() ? "منذ \(hours) س" : "\(hours)h ago"
        }
    }

    var canSell: Bool {
        guard let staff = BranchContextStore.shared.currentStaff else { return false }
        if !activeBranchID.isEmpty {
            return staff.hasPermission("pos.sell", inBranch: activeBranchID)
        }
        return staff.hasPermission("pos.sell")
    }

    var canView: Bool {
        guard let staff = BranchContextStore.shared.currentStaff else { return false }
        if !activeBranchID.isEmpty {
            return staff.hasPermission("pos.view", inBranch: activeBranchID)
        }
        return staff.hasPermission("pos.view")
    }

    var canViewHistory: Bool {
        guard let staff = BranchContextStore.shared.currentStaff else { return false }
        if !activeBranchID.isEmpty {
            return staff.hasPermission("pos.history", inBranch: activeBranchID)
        }
        return staff.hasPermission("pos.history")
    }

    var activeStaffName: String {
        let name = BranchContextStore.shared.currentStaff?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { return name }
        return Language.get("AdminPOS_ActiveCashier", alter: Language.isRTL() ? "الكاشير" : "Cashier")
    }

    func updateBranch(branchID: String) {
        let trimmed = branchID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != activeBranchID || state == .loading else { return }
        if trimmed != activeBranchID {
            // Invalidate the previous branch before accepting a new request. The service
            // completion may still arrive, but it no longer owns this readback.
            activeFetchID = nil
            isRefreshing = false
            activeBranchID = trimmed
            clearTelemetry()
            state = trimmed.isEmpty ? .ready : .loading
        }
        fetchShiftTelemetry()
    }

    func markNeedsReloadOnAppearance() {
        needsReloadOnNextAppearance = true
    }

    func handleHomeAppearance() {
        guard needsReloadOnNextAppearance else { return }
        needsReloadOnNextAppearance = false
        reload(forced: true)
    }

    func reload(forced: Bool = true) {
        let branchID = BranchContextStore.shared.activeBranch?.branchID ?? activeBranchID
        let trimmed = branchID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            activeBranchID = trimmed
        }
        if forced {
            activeFetchID = nil
        }
        fetchShiftTelemetry()
    }

    func manualRefresh() {
        guard !isRefreshing else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        reload(forced: true)
    }

    func retry() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        reload(forced: true)
    }

    private func clearTelemetry() {
        todayReceiptsCount = 0
        todaySalesTotal = 0.0
        cashSalesTotal = 0.0
        cardSalesTotal = 0.0
        creditSalesTotal = 0.0
        otherSalesTotal = 0.0
        refundsCount = 0
        lastFetchDate = nil
    }

    func fetchShiftTelemetry() {
        guard !activeBranchID.isEmpty else {
            activeFetchID = nil
            isRefreshing = false
            clearTelemetry()
            state = .ready
            return
        }

        guard activeFetchID == nil else { return }
        let requestID = UUID()
        let requestedBranchID = activeBranchID
        activeFetchID = requestID
        isRefreshing = true
        if lastFetchDate == nil {
            state = .loading
        }

        PPPOSService.shared().fetchPOSHistory(branchID: requestedBranchID) { [weak self] receipts, error in
            Task { @MainActor in
                guard let self = self,
                      self.activeFetchID == requestID,
                      self.activeBranchID == requestedBranchID else { return }
                self.activeFetchID = nil
                self.isRefreshing = false

                if let error = error {
                    // Retain a successful snapshot without presenting a failed refresh
                    // as fresh or hiding the recovery action.
                    self.state = .error(error.localizedDescription)
                    return
                }

                self.lastFetchDate = Date()
                guard let receipts = receipts else {
                    self.state = .zero
                    self.todayReceiptsCount = 0
                    self.todaySalesTotal = 0.0
                    self.cashSalesTotal = 0.0
                    self.cardSalesTotal = 0.0
                    self.creditSalesTotal = 0.0
                    self.otherSalesTotal = 0.0
                    self.refundsCount = 0
                    return
                }

                let calendar = Calendar.current
                var count = 0
                var total: Double = 0.0
                var cash: Double = 0.0
                var card: Double = 0.0
                var credit: Double = 0.0
                var other: Double = 0.0
                var refunds = 0

                for receipt in receipts {
                    let status = receipt.status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard !["cancelled", "voided"].contains(status) else { continue }
                    let isToday: Bool
                    if let created = receipt.createdAt {
                        isToday = calendar.isDateInToday(created)
                    } else {
                        isToday = false
                    }

                    if isToday {
                        count += 1
                        total += receipt.total
                        let method = receipt.paymentMethod.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                        // This is gross sales by sale method. Credit deposits,
                        // later collections, and outstanding balances are separate
                        // server projections and must not be counted again here.
                        if receipt.creditContractVersion == 1 || method == "credit" {
                            credit += receipt.total
                        } else {
                            switch method {
                            case "cash": cash += receipt.total
                            case "card", "qib": card += receipt.total
                            default: other += receipt.total
                            }
                        }
                        let hasRefund = receipt.creditContractVersion == 1
                            ? receipt.refundedMinor > 0
                            : receipt.refundedAmount > 0
                        if hasRefund {
                            refunds += 1
                        }
                    }
                }

                self.todayReceiptsCount = count
                self.todaySalesTotal = total
                self.cashSalesTotal = cash
                self.cardSalesTotal = card
                self.creditSalesTotal = credit
                self.otherSalesTotal = other
                self.refundsCount = refunds

                if count == 0 {
                    self.state = .zero
                } else {
                    self.state = .ready
                }
            }
        }
    }
}

// MARK: - Home POS: one register, one set of operational actions

private enum CommandPOSHomeCopy {
    static func text(_ suffix: String) -> String {
        Language.get("AdminPOS_Home_" + suffix, alter: "")
    }
}

private enum CommandPOSHomeShortcutTheme {
    static let registerFont = PPBrandFont.bold(24, relativeTo: .title2)
    static let titleFont = PPBrandFont.bold(18, relativeTo: .headline)
    static let symbolFont = Font.system(size: 20, weight: .semibold)
    static let titleColor = AdminSurface.primaryText
    static let surface = AdminSurface.control
    static let border = AdminSurface.hairline
    static let accent = Color(uiColor: .ppAccentText)
    static let registerSurface = AdminSurface.primary
    static let registerInk = Color.white
}

private struct CommandPOSHomeShortcutIcon: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .font(CommandPOSHomeShortcutTheme.symbolFont)
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(CommandPOSHomeShortcutTheme.accent)
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
    }
}

private struct CommandPOSHomeShortcutArrow: View {
    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        Image(systemName: layoutDirection == .rightToLeft ? "arrow.left" : "arrow.right")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(CommandPOSHomeShortcutTheme.registerInk)
            .frame(width: 32, height: 32)
            .background(CommandPOSHomeShortcutTheme.registerInk.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
    }
}

private struct CommandPOSHomePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct CommandPOSSectionWidthKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct CommandPOSDeck: View {
    var isRegular: Bool = false
    var isLandscape: Bool = false
    var containerWidth: CGFloat = 0
    let canOpenWantedPets: Bool
    let onRoute: (String) -> Void

    @ObservedObject private var branchStore = BranchContextStore.shared
    @StateObject private var telemetryStore = CommandPOSShiftTelemetryStore()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var measuredWidth: CGFloat = 0
    @State private var isTelemetryExpanded: Bool? = nil
    @State private var isSupportingActionsExpanded = false
    @State private var showsQuickExpenseSheet = false

    private var currentBranchName: String {
        let name = branchStore.currentBranchDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? Language.get("Branch_Scope_Active", alter: "") : name
    }

    private var usesColumns: Bool {
        isRegular && !dynamicTypeSize.isAccessibilitySize &&
            (measuredWidth > 0 ? measuredWidth : containerWidth) >= 740
    }

    private var showsDetails: Bool { isTelemetryExpanded ?? isRegular }
    private var hasBranch: Bool { !telemetryStore.activeBranchID.isEmpty }
    private var hasFigures: Bool { hasBranch && telemetryStore.lastFetchDate != nil }

    private var posHeaderTitleBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(CommandPOSHomeCopy.text("Title"))
                .font(PPBrandFont.bold(24, relativeTo: .title2))
                .foregroundStyle(AdminSurface.primaryText)
                .accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)

            Label(hasBranch ? currentBranchName : CommandPOSHomeCopy.text("BranchMissing"), systemImage: "building.2")
                .font(AdminType.footnote)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("home.pos.branchContext")
        }
    }

    private var posRefreshButton: some View {
        Button {
            telemetryStore.manualRefresh()
        } label: {
            HStack(spacing: 6) {
                if telemetryStore.isRefreshing {
                    ProgressView().tint(CommandPOSHomeShortcutTheme.accent)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .semibold))
                }
                if isRegular && !dynamicTypeSize.isAccessibilitySize {
                    Text(CommandPOSHomeCopy.text("Refresh"))
                        .font(AdminType.footnoteBold)
                }
            }
            .foregroundStyle(CommandPOSHomeShortcutTheme.accent)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
        }
        .buttonStyle(CommandPOSHomePressStyle())
        .disabled(telemetryStore.isRefreshing)
        .accessibilityLabel(CommandPOSHomeCopy.text("Refresh"))
        .accessibilityHint(CommandPOSHomeCopy.text("RefreshHint"))
        .accessibilityIdentifier("home.pos.refreshButton")
        .keyboardShortcut("r", modifiers: [.command, .shift])
    }

    @ViewBuilder
    private var posHeaderView: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                posHeaderTitleBlock
                HStack(alignment: .center, spacing: 8) {
                    if let updatedAt = telemetryStore.lastFetchDate {
                        updatedMetadata(updatedAt, alignment: .leading)
                    }
                    Spacer(minLength: 8)
                    posRefreshButton
                }
            }
        } else {
            HStack(alignment: .center, spacing: 8) {
                posHeaderTitleBlock
                    .layoutPriority(1)

                Spacer(minLength: 4)

                HStack(alignment: .center, spacing: 8) {
                    if let updatedAt = telemetryStore.lastFetchDate {
                        updatedMetadata(updatedAt, alignment: .trailing)
                    }
                    posRefreshButton
                }
            }
        }
    }

    private var slipHorizontalInset: CGFloat {
        if dynamicTypeSize.isAccessibilitySize { return 5 }
        return isRegular ? 11 : 9
    }

    private var registerSlipShape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: 16,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 16,
            style: .continuous
        )
    }

    private var registerConsole: some View {
        VStack(alignment: .leading, spacing: 0) {
            registerLedger
                .padding(.horizontal, slipHorizontalInset)
                .padding(.bottom, -4)
                .zIndex(0)
            registerActions
                .zIndex(1)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            posHeaderView
            if usesColumns {
                HStack(alignment: .top, spacing: 12) {
                    registerConsole
                        .frame(maxWidth: .infinity, alignment: .leading)
                    supportingActions.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                registerConsole
                supportingActions
            }
        }
        .padding(isRegular ? 18 : 12)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(AdminSurface.hairline.opacity(contrast == .increased ? 1 : 0.42), lineWidth: contrast == .increased ? 1.5 : 0.7)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: Language.isRTL() ? "ar" : "en"))
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: CommandPOSSectionWidthKey.self, value: geometry.size.width)
            }
        }
        .onPreferenceChange(CommandPOSSectionWidthKey.self) { width in
            if abs(measuredWidth - width) > 0.5 {
                DispatchQueue.main.async {
                    measuredWidth = width
                }
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                telemetryStore.updateBranch(branchID: branchStore.activeBranch?.branchID ?? "")
                telemetryStore.handleHomeAppearance()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("AdminCommandCenterHomeDidAppearNotification")).receive(on: RunLoop.main)) { _ in
            DispatchQueue.main.async {
                telemetryStore.handleHomeAppearance()
            }
        }
        .onReceive(branchStore.$activeBranch) { branch in
            DispatchQueue.main.async {
                telemetryStore.updateBranch(branchID: branch?.branchID ?? "")
            }
        }
        .onChange(of: showsQuickExpenseSheet) { isShowing in
            if !isShowing {
                DispatchQueue.main.async {
                    telemetryStore.handleHomeAppearance()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("PPAccountingDataDidChangeNotification")).receive(on: RunLoop.main)) { _ in
            DispatchQueue.main.async {
                telemetryStore.reload(forced: true)
            }
        }
        .fullScreenCover(isPresented: $showsQuickExpenseSheet) {
            CommandPOSQuickExpenseSheet(currentBranchName: currentBranchName, onRoute: onRoute)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.pos.section")
    }

    // AXIOM OMEGA S5: minimal-control flat-bottom sales slip connected directly to the Start-a-Sale CTA.
    private var registerLedger: some View {
        let shape = registerSlipShape
        return shiftSummary
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .background {
                ZStack {
                    shape.fill(AdminSurface.control)
                    shape.fill(
                        LinearGradient(
                            colors: [
                                CommandPOSHomeShortcutTheme.accent.opacity(colorScheme == .dark ? 0.14 : 0.09),
                                .clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay {
                if contrast == .increased {
                    shape
                        .strokeBorder(AdminSurface.primaryText.opacity(0.42), lineWidth: 1.15)
                        .padding(.bottom, -1.5)
                        .clipShape(shape)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
    }

    private var posAccessBadge: some View {
        Label(accessTitle, systemImage: telemetryStore.canSell ? "checkmark.circle" : (telemetryStore.canView ? "eye" : "lock"))
            .font(PPBrandFont.medium(12, relativeTo: .caption))
            .foregroundStyle(CommandPOSHomeShortcutTheme.registerInk.opacity(0.9))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func startSaleButtonLabel(ctaShape: RoundedRectangle) -> some View {
        HStack(alignment: .center, spacing: 12) {
            if !dynamicTypeSize.isAccessibilitySize {
                Image(systemName: "barcode.viewfinder")
                    .font(.system(size: 30, weight: .medium))
                    .symbolRenderingMode(.monochrome)
                    .frame(width: 48, height: 48)
                    .background(CommandPOSHomeShortcutTheme.registerInk.opacity(0.14), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(CommandPOSHomeCopy.text(telemetryStore.canSell ? "StartSale" : "Browse"))
                    .font(CommandPOSHomeShortcutTheme.registerFont)
                    .fixedSize(horizontal: false, vertical: true)
                Text(CommandPOSHomeCopy.text(telemetryStore.canSell ? "SaleCue" : "BrowseDetail"))
                    .font(PPBrandFont.regular(14, relativeTo: .subheadline))
                    .fixedSize(horizontal: false, vertical: true)
                posAccessBadge
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !dynamicTypeSize.isAccessibilitySize {
                CommandPOSHomeShortcutArrow()
            }
        }
        .foregroundStyle(CommandPOSHomeShortcutTheme.registerInk)
        .padding(13)
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .background(
            LinearGradient(colors: [CommandPOSHomeShortcutTheme.registerSurface, CommandPOSHomeShortcutTheme.registerSurface.opacity(0.92)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: ctaShape
        )
        .contentShape(RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous))
    }

    private var registerActions: some View {
        let ctaShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                telemetryStore.markNeedsReloadOnAppearance()
                onRoute("pos")
            } label: {
                startSaleButtonLabel(ctaShape: ctaShape)
            }
            .buttonStyle(CommandPOSHomePressStyle())
            .background {
                ctaShape.fill(AdminSurface.surface)
            }
            .keyboardShortcut("n", modifiers: .command)
            .accessibilityLabel(CommandPOSHomeCopy.text(telemetryStore.canSell ? "StartSale" : "Browse"))
            .accessibilityValue(accessTitle)
            .accessibilityHint(CommandPOSHomeCopy.text("StartHint"))
            .accessibilityIdentifier(isRegular ? "admin.command.pos.card" : "home.pos.startSale")

            if isRegular {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    telemetryStore.markNeedsReloadOnAppearance()
                    onRoute("pos")
                } label: {
                    Label(CommandPOSHomeCopy.text("QuickScan"), systemImage: "viewfinder")
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(CommandPOSHomeShortcutTheme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 44)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentShape(Rectangle())
                }
                .buttonStyle(CommandPOSHomePressStyle())
                .keyboardShortcut("b", modifiers: .command)
                .accessibilityIdentifier("home.pos.quickScan")
            }
        }
    }

    private var accessTitle: String {
        if telemetryStore.canSell { return CommandPOSHomeCopy.text("Ready") }
        if telemetryStore.canView { return CommandPOSHomeCopy.text("ViewOnly") }
        return CommandPOSHomeCopy.text("Restricted")
    }

    private var fadedHorizontalSeparator: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: CommandPOSHomeShortcutTheme.border.opacity(contrast == .increased ? 0.8 : 0.5), location: 0.12),
                        .init(color: CommandPOSHomeShortcutTheme.border.opacity(contrast == .increased ? 0.8 : 0.5), location: 0.88),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var fadedVerticalSeparator: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: CommandPOSHomeShortcutTheme.border.opacity(contrast == .increased ? 0.8 : 0.5), location: 0.14),
                        .init(color: CommandPOSHomeShortcutTheme.border.opacity(contrast == .increased ? 0.8 : 0.5), location: 0.86),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func openReceipts() {
        telemetryStore.markNeedsReloadOnAppearance()
        onRoute("posHistory")
    }

    private func openProforma() {
        telemetryStore.markNeedsReloadOnAppearance()
        onRoute("proformaInvoices")
    }

    private func presentQuickExpense() {
        telemetryStore.markNeedsReloadOnAppearance()
        showsQuickExpenseSheet = true
    }

    private var activeSupportingActions: [AnyView] {
        var actions: [AnyView] = []
        actions.append(AnyView(
            CommandPOSHomeAction(title: CommandPOSHomeCopy.text("Receipts"),
                                 detail: CommandPOSHomeCopy.text("ReceiptsDetail"),
                                 symbol: "doc.text.magnifyingglass", identifier: "home.pos.receipts",
                                 action: openReceipts)
        ))
        if telemetryStore.canView || telemetryStore.canSell {
            actions.append(AnyView(
                CommandPOSHomeAction(title: Language.get("Proforma_Title", alter: nil),
                                     detail: Language.get("Proforma_Subtitle", alter: nil),
                                     symbol: "doc.text", identifier: "home.pos.proforma",
                                     action: openProforma)
            ))
        }
        actions.append(AnyView(
            CommandPOSHomeAction(title: CommandPOSHomeCopy.text("Expense"),
                                 detail: CommandPOSHomeCopy.text("ExpenseDetail"),
                                 symbol: "plus.circle", identifier: "home.pos.expense",
                                 action: presentQuickExpense)
        ))
        if canOpenWantedPets {
            actions.append(AnyView(
                CommandPOSHomeAction(title: CommandPOSHomeCopy.text("Wanted"),
                                     detail: CommandPOSHomeCopy.text("WantedDetail"),
                                     symbol: "pawprint", identifier: "pos.wantedPets.entry") {
                    telemetryStore.markNeedsReloadOnAppearance()
                    onRoute("wantedPets")
                }
                .accessibilityHint(Language.get("WantedPets_POS_Entry_Hint", alter: ""))
            ))
        }
        return actions
    }

    // Keep the original hardware-keyboard shortcuts registered even while the
    // visual action grid is collapsed and removed from the accessibility tree.
    private var supportingActionKeyboardShortcuts: some View {
        HStack(spacing: 0) {
            Button(action: openReceipts) { Text(CommandPOSHomeCopy.text("Receipts")) }
                .keyboardShortcut("h", modifiers: .command)
            if telemetryStore.canView || telemetryStore.canSell {
                Button(action: openProforma) { Text(Language.get("Proforma_Title", alter: nil)) }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
            }
            Button(action: presentQuickExpense) { Text(CommandPOSHomeCopy.text("Expense")) }
                .keyboardShortcut("e", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private var supportingActions: some View {
        let actions = activeSupportingActions
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                let toggle = { isSupportingActionsExpanded.toggle() }
                if reduceMotion {
                    toggle()
                } else {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88), toggle)
                }
            } label: {
                HStack(spacing: 10) {
                    Text(CommandPOSHomeCopy.text("MoreActions"))
                        .font(AdminType.calloutBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(String(format: CommandPOSHomeCopy.text("ActionsAvailableFormat"), actions.count))
                        .font(AdminType.footnote)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                    Image(systemName: isSupportingActionsExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(CommandPOSHomeShortcutTheme.accent)
                        .frame(width: 24, height: 24)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(AdminSurface.hairline.opacity(contrast == .increased ? 1 : 0.55), lineWidth: contrast == .increased ? 1.25 : 0.7)
                        .allowsHitTesting(false)
                }
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(CommandPOSHomePressStyle())
            .accessibilityLabel(CommandPOSHomeCopy.text("MoreActions"))
            .accessibilityValue(String(format: CommandPOSHomeCopy.text("ActionsAvailableFormat"), actions.count) + ", " + CommandPOSHomeCopy.text(isSupportingActionsExpanded ? "Expanded" : "Collapsed"))
            .accessibilityHint(CommandPOSHomeCopy.text("ActionsDisclosureHint"))
            .accessibilityIdentifier("home.pos.supportingActionsDisclosure")

            if isSupportingActionsExpanded {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                    ForEach(0..<actions.count, id: \.self) { index in
                        actions[index]
                    }
                }
                .accessibilityElement(children: .contain)
                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .top)))
            }

            supportingActionKeyboardShortcuts
        }
    }

    private var showsSourceStatus: Bool {
        if !hasBranch || telemetryStore.isRefreshing || telemetryStore.state == .zero {
            return true
        }
        if case .error = telemetryStore.state {
            return true
        }
        return false
    }

    private var shiftSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)) {
                    isTelemetryExpanded = !showsDetails
                }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 8) {
                        shiftHeading
                        Spacer(minLength: 0)
                        disclosureIcon
                    }
                    shiftTotal
                }
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(CommandPOSHomePressStyle())
            .accessibilityLabel(CommandPOSHomeCopy.text(showsDetails ? "HideDetails" : "Details"))
            .accessibilityValue(CommandPOSHomeCopy.text(showsDetails ? "ExpandValue" : "CollapseValue") +
                                (hasFigures ? ", " + telemetryStore.formattedTodaySales : ""))
            .accessibilityIdentifier("home.pos.salesDisclosure")

            if showsSourceStatus {
                sourceStatus
            }
            if showsDetails && hasFigures {
                VStack(spacing: 16) {
                    rule
                    CommandPOSHomeFigures(telemetryStore: telemetryStore, usesColumns: usesColumns)
                }
                .padding(.top, 8)
                .transition(.opacity)
            }
        }
    }

    private var shiftHeading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Language.get("AdminPOS_TodaySales_Title", alter: ""))
                .font(AdminType.footnoteBold)
                .foregroundStyle(AdminSurface.primaryText)
            if hasFigures {
                HStack(spacing: 5) {
                    Text(String(telemetryStore.todayReceiptsCount))
                        .monospacedDigit()
                        .environment(\.layoutDirection, .leftToRight)
                    Text(Language.get("AdminPOS_Metric_Receipts", alter: ""))
                }
                .font(AdminType.caption)
                .foregroundStyle(AdminSurface.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var shiftTotal: some View {
        if hasFigures {
            Text(telemetryStore.formattedTodaySales)
                .font(PPBrandFont.bold(32, relativeTo: .largeTitle))
                .foregroundStyle(AdminSurface.primaryText)
                .monospacedDigit()
                .environment(\.layoutDirection, .leftToRight)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var disclosureIcon: some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 12, weight: .semibold))
            .rotationEffect(.degrees(showsDetails ? 180 : 0))
            .foregroundStyle(CommandPOSHomeShortcutTheme.accent)
            .frame(width: 32, height: 32)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var sourceStatus: some View {
        if !hasBranch {
            statusText(CommandPOSHomeCopy.text("BranchMissing"), symbol: "building.2", isError: false)
        } else if telemetryStore.isRefreshing {
            statusText(CommandPOSHomeCopy.text("Loading"), symbol: "arrow.clockwise", isError: false)
        } else if case .error = telemetryStore.state {
            statusText(CommandPOSHomeCopy.text("Error"), symbol: "exclamationmark.circle", isError: true)
            if hasFigures {
                Text(CommandPOSHomeCopy.text("Retained"))
                    .font(AdminType.footnote)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { telemetryStore.retry() } label: {
                Label(CommandPOSHomeCopy.text("Refresh"), systemImage: "arrow.clockwise")
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(AdminSurface.primaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(CommandPOSHomePressStyle())
            .accessibilityIdentifier("home.pos.retry")
        } else if telemetryStore.state == .zero {
            statusText(CommandPOSHomeCopy.text("Empty"), symbol: "tray", isError: false)
        }
    }

    private var updatedLabel: some View { Text(CommandPOSHomeCopy.text("Updated")) }

    private func updatedMetadata(_ date: Date, alignment: HorizontalAlignment = .trailing) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                updatedLabel.fixedSize()
                updatedTime(date).fixedSize()
            }
            VStack(alignment: alignment, spacing: 1) {
                updatedLabel
                updatedTime(date)
            }
        }
        .font(AdminType.caption)
        .foregroundStyle(AdminSurface.secondaryText)
        .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.pos.lastUpdated")
    }

    private func updatedTime(_ date: Date) -> some View {
        Text(date, style: .time)
            .monospacedDigit()
            .environment(\.layoutDirection, .leftToRight)
    }

    private func statusText(_ text: String, symbol: String, isError: Bool) -> some View {
        Label(text, systemImage: symbol)
            .font(AdminType.footnote)
            .foregroundStyle(isError ? AdminSurface.crimson : AdminSurface.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var rule: some View {
        Rectangle().fill(AdminSurface.hairline).frame(height: 1).accessibilityHidden(true)
    }
}

private struct CommandPOSHomeAction: View {
    let title: String
    let detail: String
    let symbol: String
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    CommandPOSHomeShortcutIcon(symbol: symbol)
                        .frame(width: 34, height: 34)
                        .background(CommandPOSHomeShortcutTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(AdminType.calloutBold)
                    .foregroundStyle(CommandPOSHomeShortcutTheme.titleColor)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(CommandPOSHomeShortcutTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(CommandPOSHomePressStyle())
        .accessibilityLabel(title)
        .accessibilityHint(detail)
        .accessibilityIdentifier(identifier)
    }
}

private struct CommandPOSHomeFigures: View {
    @ObservedObject var telemetryStore: CommandPOSShiftTelemetryStore
    let usesColumns: Bool

    private var cashColor: Color { AdminSurface.emerald }
    private var cardColor: Color { AdminSurface.primaryText }
    private var creditColor: Color { CommandPOSHomeShortcutTheme.accent }
    private var otherColor: Color { AdminSurface.secondaryText.opacity(0.55) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if usesColumns {
                HStack(alignment: .top, spacing: 32) {
                    receiptFigures.frame(maxWidth: .infinity)
                    tenderFigures.frame(maxWidth: .infinity)
                }
            } else {
                receiptFigures
                Rectangle().fill(AdminSurface.hairline).frame(height: 1).accessibilityHidden(true)
                tenderFigures
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var receiptFigures: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) {
                statistic("AdminPOS_Metric_Receipts", value: String(telemetryStore.todayReceiptsCount))
                statistic("AdminPOS_Metric_AOV", value: telemetryStore.formattedAverageOrderValue)
                statistic("AdminPOS_Metric_Refunds", value: String(telemetryStore.refundsCount))
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(spacing: 12) {
                figure("AdminPOS_Metric_Receipts", value: String(telemetryStore.todayReceiptsCount))
                figure("AdminPOS_Metric_AOV", value: telemetryStore.formattedAverageOrderValue)
                figure("AdminPOS_Metric_Refunds", value: String(telemetryStore.refundsCount))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statistic(_ key: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Language.get(key, alter: ""))
                .font(AdminType.caption)
                .foregroundStyle(AdminSurface.secondaryText)
            Text(value)
                .font(PPBrandFont.bold(20, relativeTo: .title3))
                .foregroundStyle(AdminSurface.primaryText)
                .monospacedDigit()
                .environment(\.layoutDirection, .leftToRight)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Language.get(key, alter: ""))
        .accessibilityValue(value)
    }

    private var tenderFigures: some View {
        VStack(spacing: 12) {
            figure("AdminPOS_Tender_Cash", value: telemetryStore.formattedCashSales, tint: cashColor)
            figure("AdminPOS_Tender_Card", value: telemetryStore.formattedCardSales, tint: cardColor)
            figure("AdminPOS_Tender_Credit", value: telemetryStore.formattedCreditSales, tint: creditColor)
            if telemetryStore.otherSalesTotal > 0 {
                figure("AdminPOS_Tender_Other", value: telemetryStore.formattedOtherSales, tint: otherColor)
            }
            if telemetryStore.todaySalesTotal > 0 {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        cashColor.frame(width: geometry.size.width * telemetryStore.cashRatio)
                        cardColor.frame(width: geometry.size.width * telemetryStore.cardRatio)
                        creditColor.frame(width: geometry.size.width * telemetryStore.creditRatio)
                        otherColor.frame(width: geometry.size.width * telemetryStore.otherRatio)
                    }
                }
                .frame(height: 5)
                .clipShape(Capsule())
                .accessibilityHidden(true)
            }
            if telemetryStore.creditSalesTotal > 0 {
                Text(Language.get("AdminPOS_Tender_CreditDetail", alter: nil))
                    .font(AdminType.caption)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func figure(_ key: String, value: String, tint: Color? = nil) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                figureLabel(key, tint: tint).fixedSize(horizontal: true, vertical: true)
                Spacer(minLength: 0)
                figureValue(value).fixedSize(horizontal: true, vertical: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                figureLabel(key, tint: tint)
                figureValue(value)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Language.get(key, alter: ""))
        .accessibilityValue(value)
    }

    private func figureLabel(_ key: String, tint: Color?) -> some View {
        HStack(spacing: 7) {
            if let tint {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
            }
            Text(Language.get(key, alter: ""))
                .font(AdminType.subheadline)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func figureValue(_ value: String) -> some View {
        Text(value)
            .font(AdminType.headline)
            .foregroundStyle(AdminSurface.primaryText)
            .monospacedDigit()
            .environment(\.layoutDirection, .leftToRight)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Category-Defining POS Shift Expense Studio (Dedicated iPhone & iPad Architectures)

@MainActor
private final class CommandPOSQuickExpensePresenter: ObservableObject {
    @Published var amountText: String = ""
    @Published var selectedCategory: String = "supplies"
    @Published var descriptionText: String = ""
    @Published var isSubmitting: Bool = false
    @Published var errorMessage: String? = nil
    @Published var showSuccessBanner: Bool = false
    @Published var recentVouchers: [PPAccountingExpense] = []
    @Published var todayExpenseTotal: Double = 0.0
    @Published var todayExpenseCount: Int = 0

    struct ReasonTagItem: Hashable {
        let key: String
        let fallback: String
        var localizedText: String {
            Language.get(key, alter: fallback)
        }
    }

    struct CategoryItem: Identifiable, Hashable {
        let id: String
        let titleKey: String
        let fallback: String
        let icon: String
        let iconTintColor: Color
        let iconBgColor: Color
        let tags: [ReasonTagItem]

        var localizedTitle: String {
            Language.get(titleKey, alter: fallback)
        }

        var reasonTags: [String] {
            tags.map { $0.localizedText }
        }
    }

    let categories: [CategoryItem] = [
        CategoryItem(
            id: "salary",
            titleKey: "AdminPOS_Category_Salary",
            fallback: "راتب",
            icon: "person.2.fill",
            iconTintColor: .white,
            iconBgColor: Color(red: 0.65, green: 0.48, blue: 0.96),
            tags: [
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_SalaryAdvance", fallback: "سلفة موظف"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Bonus", fallback: "مكافأة فورية"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Transport", fallback: "بدل انتقال")
            ]
        ),
        CategoryItem(
            id: "rent",
            titleKey: "AdminPOS_Category_Rent",
            fallback: "إيجار",
            icon: "building.2.fill",
            iconTintColor: .white,
            iconBgColor: Color(red: 0.96, green: 0.56, blue: 0.24),
            tags: [
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_StoreRent", fallback: "دفعة إيجار فرع"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_HousingRent", fallback: "إيجار سكن موظفين"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_WarehouseRent", fallback: "إيجار مستودع")
            ]
        ),
        CategoryItem(
            id: "supplies",
            titleKey: "AdminPOS_Category_Supplies",
            fallback: "لوازم",
            icon: "shippingbox.fill",
            iconTintColor: .white,
            iconBgColor: Color(red: 0.18, green: 0.56, blue: 0.98),
            tags: [
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Bags", fallback: "أكياس ومواد تغليف"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Cleaning", fallback: "منظفات ومطهرات فرع"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Water", fallback: "مياه وضيافة عملاء"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Supplies", fallback: "أدوات ومستلزمات متجر")
            ]
        ),
        CategoryItem(
            id: "bills",
            titleKey: "AdminPOS_Category_Bills",
            fallback: "فواتير",
            icon: "bolt.fill",
            iconTintColor: Color(red: 0.92, green: 0.62, blue: 0.05),
            iconBgColor: Color(red: 0.99, green: 0.93, blue: 0.76),
            tags: [
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Electricity", fallback: "فاتورة كهرباء وماء"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Telecom", fallback: "فاتورة إنترنت واتصالات"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Municipal", fallback: "رسوم بلدية وتراخيص")
            ]
        ),
        CategoryItem(
            id: "marketing",
            titleKey: "AdminPOS_Category_Marketing",
            fallback: "تسويق",
            icon: "megaphone.fill",
            iconTintColor: Color(red: 0.95, green: 0.28, blue: 0.50),
            iconBgColor: Color(red: 0.99, green: 0.88, blue: 0.92),
            tags: [
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_LocalAds", fallback: "إعلانات وترويج محلي"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_PrintAds", fallback: "مطبوعات وبنرات فرع"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_PromoGifts", fallback: "عينات وهدايا ترويجية")
            ]
        ),
        CategoryItem(
            id: "logistics",
            titleKey: "AdminPOS_Category_Logistics",
            fallback: "اللوجستيات والتوصيل",
            icon: "truck.box.fill",
            iconTintColor: Color(red: 0.32, green: 0.44, blue: 0.94),
            iconBgColor: Color(red: 0.89, green: 0.92, blue: 0.99),
            tags: [
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Delivery", fallback: "أجرة توصيل طارئة"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_ExpressShipping", fallback: "شحن وتوصيل مستعجل"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_DriverTip", fallback: "إكرامية سائق معتمدة"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_VehicleFuel", fallback: "وقود مركبة التوصيل")
            ]
        ),
        CategoryItem(
            id: "clinic",
            titleKey: "AdminPOS_Category_Clinic",
            fallback: "العيادة واللوازم الطبية",
            icon: "cross.case.fill",
            iconTintColor: Color(red: 0.12, green: 0.72, blue: 0.46),
            iconBgColor: Color(red: 0.88, green: 0.97, blue: 0.92),
            tags: [
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_MedicalGauze", fallback: "شاش ومطهرات طبية"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Medicines", fallback: "أدوية وإسعافات أولية"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_VetConsumables", fallback: "مستهلكات عيادة بيطرية")
            ]
        ),
        CategoryItem(
            id: "tech_maintenance",
            titleKey: "AdminPOS_Category_TechMaintenance",
            fallback: "التقنية والصيانة",
            icon: "wrench.and.screwdriver.fill",
            iconTintColor: Color(red: 0.14, green: 0.68, blue: 0.80),
            iconBgColor: Color(red: 0.88, green: 0.96, blue: 0.98),
            tags: [
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Maintenance", fallback: "صيانة عاجلة وأدوات"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Printer", fallback: "صيانة طابعة وفواتير"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Lighting", fallback: "إضاءة وكهرباء فرع"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Plumbing", fallback: "سباكة ومغاسل")
            ]
        ),
        CategoryItem(
            id: "inventory",
            titleKey: "AdminPOS_Category_Inventory",
            fallback: "المخزون والتوريد",
            icon: "cube.box.fill",
            iconTintColor: Color(red: 0.28, green: 0.58, blue: 0.92),
            iconBgColor: Color(red: 0.90, green: 0.95, blue: 1.0),
            tags: [
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_UrgentStock", fallback: "شراء بضاعة عاجلة"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_FreightFee", fallback: "رسوم تفريغ ونقل بضاعة"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_ShippingCartons", fallback: "تغليف وكراتين شحن")
            ]
        ),
        CategoryItem(
            id: "other",
            titleKey: "AdminPOS_Category_Other",
            fallback: "أخرى",
            icon: "ellipsis",
            iconTintColor: Color(red: 0.48, green: 0.50, blue: 0.55),
            iconBgColor: Color(red: 0.91, green: 0.92, blue: 0.94),
            tags: [
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Sundry", fallback: "نثريات تشغيلية"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_BranchPurchases", fallback: "مشتريات عاجلة للفرع"),
                ReasonTagItem(key: "AdminPOS_QuickExpense_Reason_Utilities", fallback: "رسوم خدمات عامة")
            ]
        )
    ]

    var currentCategoryItem: CategoryItem {
        categories.first(where: { $0.id == selectedCategory }) ?? categories[0]
    }

    var parsedAmount: Double? {
        let clean = amountText.normalizedEnglishDigits(allowsDecimal: true)
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let val = Double(clean), val > 0, val.isFinite else { return nil }
        return val
    }

    var formattedAmountDisplay: String {
        let text = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "0.00" : text
    }

    func addPreset(delta: Double) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let current = parsedAmount ?? 0.0
        let newTotal = current + delta
        if newTotal == floor(newTotal) {
            amountText = String(format: "%.2f", newTotal)
        } else {
            amountText = String(format: "%.2f", newTotal)
        }
        errorMessage = nil
    }

    func clearAmount() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        amountText = ""
        errorMessage = nil
    }

    func selectCategory(_ categoryId: String) {
        UISelectionFeedbackGenerator().selectionChanged()
        selectedCategory = categoryId
    }

    func applyReasonTag(_ tag: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        descriptionText = tag
    }

    func loadShiftTelemetry() {
        let allExpenses = PPAccountingService.shared().expenses ?? []
        let calendar = Calendar.current
        let todayExpenses = allExpenses.filter { expense in
            guard let created = expense.createdAt else { return false }
            return calendar.isDateInToday(created)
        }
        recentVouchers = Array(todayExpenses.prefix(8))
        todayExpenseCount = todayExpenses.count
        todayExpenseTotal = todayExpenses.reduce(0.0) { $0 + $1.amount }
    }

    private var onExpenseSuccess: (@MainActor @Sendable () -> Void)? = nil

    func submitExpense(onSuccess: (@MainActor @Sendable () -> Void)? = nil) {
        if let onSuccess {
            self.onExpenseSuccess = onSuccess
        }
        guard let amount = parsedAmount else {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            errorMessage = Language.get("AdminPOS_QuickExpense_ValidationAmount", alter: "يرجى إدخال مبلغ صالح أكبر من صفر")
            return
        }

        errorMessage = nil
        isSubmitting = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        PPAccountingService.shared().addExpense(
            amount,
            category: selectedCategory,
            description: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines)
        ) { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isSubmitting = false
                if let error = error {
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    self.errorMessage = error.localizedDescription
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        self.showSuccessBanner = true
                    }
                    self.loadShiftTelemetry()
                    NotificationCenter.default.post(name: Notification.Name("PPAccountingDataDidChangeNotification"), object: nil)
                    try? await Task.sleep(nanoseconds: 850_000_000)
                    guard !Task.isCancelled else { return }
                    self.onExpenseSuccess?()
                }
            }
        }
    }
}

// MARK: - Dedicated Button Press Style with Haptic Spring

private struct CommandQuickExpensePressStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? (reduceMotion ? 0.98 : 0.96) : 1.0)
            .opacity(configuration.isPressed ? 0.90 : 1.0)
            .animation(configuration.isPressed ? (reduceMotion ? nil : .easeOut(duration: 0.08)) : (reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72)), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

// MARK: - iPhone Dedicated Architecture: Thumb-Zone Express Cashier Studio

private struct CommandPOSQuickExpenseView_iPhone: View {
    @ObservedObject var presenter: CommandPOSQuickExpensePresenter
    let currentBranchName: String
    let onRoute: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let coral = Color(red: 0.96, green: 0.44, blue: 0.30)

    var body: some View {
        NavigationView {
            ZStack {
                (colorScheme == .dark ? Color(white: 0.08) : Color(white: 0.97))
                    .ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 16) {
                        // 1. Active Shift Status Filament
                        activeShiftFilament

                        // 2. Tactile Cash Voucher Slip (Hero Chamber)
                        digitalVoucherSlip

                        // 3. Rapid Denomination Preset Bubbles
                        denominationBubblesRow

                        // 4. Category Selector (2-Column Grid matching media_1789251697960.png)
                        categoryCarouselDeck

                        // 5. Smart Contextual Auto-Fill Reason Tags
                        quickReasonTagsDeck

                        // 6. Reason & Notes Field
                        notesInputCard

                        // 7. Micro Shift Footprint Summary
                        shiftFootprintPill

                        // 8. Security & Immutable Audit Notice
                        auditAssuranceFilament

                        // 9. Error Banner (if present)
                        if let error = presenter.errorMessage {
                            errorBanner(message: error)
                        }

                        // 10. Success Confirmation Seal
                        if presenter.showSuccessBanner {
                            successBanner
                        }

                        // 11. Primary Sticky Commit Action Button
                        submitActionButton

                        // 12. General Accounting Deep Link
                        viewAccountingLink
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Text(Language.get("Cancel", alter: "إلغاء"))
                            .font(PPBeirutiFont.bold(15, relativeTo: .body))
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(Language.get("AdminPOS_QuickExpense_SheetTitle", alter: "تسجيل مصروف وردية"))
                            .font(PPBeirutiFont.bold(16, relativeTo: .headline))
                            .foregroundStyle(AdminSurface.primaryText)
                            .multilineTextAlignment(.center)

                        Text(currentBranchName)
                            .font(PPBeirutiFont.regular(12, relativeTo: .caption))
                            .foregroundStyle(AdminCommandInk.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear {
            DispatchQueue.main.async {
                presenter.loadShiftTelemetry()
            }
        }
    }

    private var activeShiftFilament: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Color(red: 0.10, green: 0.74, blue: 0.54))
                .frame(width: 7, height: 7)
                .shadow(color: Color(red: 0.10, green: 0.74, blue: 0.54).opacity(0.6), radius: 3)

            Text(Language.get("AdminPOS_QuickExpense_ActiveShiftPill", alter: "الوردية نشطة • صرف مباشر"))
                .font(PPBeirutiFont.bold(11.5, relativeTo: .caption))
                .foregroundStyle(Color(red: 0.10, green: 0.74, blue: 0.54))
                .multilineTextAlignment(.leading)

            Spacer(minLength: 0)

            Text(currentBranchName)
                .font(PPBeirutiFont.medium(11, relativeTo: .caption2))
                .foregroundStyle(AdminCommandInk.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
                )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.12) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.35 : 0.15), lineWidth: 0.75)
        )
    }

    private var digitalVoucherSlip: some View {
        VStack(spacing: 8) {
            HStack {
                Text(Language.get("AdminPOS_QuickExpense_Amount", alter: "مبلغ المصروف (ر.ق)"))
                    .font(PPBeirutiFont.bold(12.5, relativeTo: .subheadline))
                    .foregroundStyle(AdminCommandInk.secondary)
                    .multilineTextAlignment(.leading)

                Spacer()

                if !presenter.amountText.isEmpty {
                    Button {
                        presenter.clearAmount()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text(Language.get("AdminPOS_QuickExpense_Clear", alter: "تفريغ"))
                                .font(PPBeirutiFont.medium(11, relativeTo: .caption2))
                        }
                        .foregroundStyle(AdminSurface.secondaryText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                        )
                    }
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("0.00", text: $presenter.amountText)
                    .font(PPBeirutiFont.bold(42, relativeTo: .largeTitle))
                    .foregroundStyle(coral)
                    .multilineTextAlignment(.center)
                    .keyboardType(.decimalPad)
                    .onChange(of: presenter.amountText) { val in
                        let clean = val.normalizedEnglishDigits(allowsDecimal: true)
                        if clean != val { presenter.amountText = clean }
                        if presenter.errorMessage != nil { presenter.errorMessage = nil }
                    }

                Text(Language.get("Currency_QAR", alter: Language.isRTL() ? "ر.ق" : "QAR"))
                    .font(PPBeirutiFont.bold(16, relativeTo: .headline))
                    .foregroundStyle(coral)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        coral.opacity(colorScheme == .dark ? 0.22 : 0.12),
                        in: Capsule()
                    )
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.14) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .strokeBorder(coral.opacity(colorScheme == .dark ? 0.35 : 0.20), lineWidth: 1.2)
        )
        .shadow(color: coral.opacity(colorScheme == .dark ? 0.18 : 0.06), radius: 8, y: 3)
    }

    private var denominationBubblesRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Language.get("AdminPOS_QuickExpense_QuickPresets", alter: "فئات الإضافة السريعة"))
                .font(PPBeirutiFont.bold(11.5, relativeTo: .caption))
                .foregroundStyle(AdminCommandInk.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    let presets: [Double] = [10, 25, 50, 100, 500]
                    ForEach(presets, id: \.self) { val in
                        Button {
                            presenter.addPreset(delta: val)
                        } label: {
                            HStack(spacing: 2.5) {
                                Text("+")
                                    .font(PPBeirutiFont.bold(11, relativeTo: .caption2))
                                Text(String(format: "%.0f", val))
                                    .font(PPBeirutiFont.bold(13, relativeTo: .subheadline))
                                Text(Language.get("Currency_QAR", alter: Language.isRTL() ? "ر.ق" : "QAR"))
                                    .font(PPBeirutiFont.medium(9.5, relativeTo: .caption2))
                            }
                            .foregroundStyle(AdminSurface.primaryText)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(
                                Capsule()
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.white)
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.40 : 0.22), lineWidth: 0.8)
                            )
                            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.15 : 0.03), radius: 3, y: 1.5)
                        }
                        .buttonStyle(CommandQuickExpensePressStyle(reduceMotion: reduceMotion))
                    }
                }
                .padding(.horizontal, 1)
                .padding(.vertical, 2)
            }
        }
    }

    private var categoryCarouselDeck: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Language.get("AdminPOS_QuickExpense_Category", alter: "التصنيف"))
                .font(PPBeirutiFont.bold(13, relativeTo: .headline))
                .foregroundStyle(AdminCommandInk.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 2)

            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8),
                GridItem(.flexible(), spacing: 8)
            ], spacing: 8) {
                ForEach(presenter.categories) { cat in
                    let isSelected = presenter.selectedCategory == cat.id
                    Button {
                        presenter.selectCategory(cat.id)
                    } label: {
                        HStack(spacing: 6) {
                            ZStack {
                                RoundedRectangle(cornerRadius: CommandCorner.chip, style: .continuous)
                                    .fill(cat.iconBgColor)
                                    .frame(width: 30, height: 30)

                                Image(systemName: cat.icon)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(cat.iconTintColor)
                            }

                            Text(cat.localizedTitle)
                                .font(PPBeirutiFont.bold(11.5, relativeTo: .caption))
                                .foregroundStyle(isSelected ? AdminSurface.primaryText : AdminSurface.primaryText.opacity(0.90))
                                .lineLimit(2)
                                .minimumScaleFactor(0.70)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 0)

                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Color(red: 0.85, green: 0.15, blue: 0.35))
                            }
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                                .fill(
                                    isSelected
                                        ? (colorScheme == .dark ? Color.blue.opacity(0.18) : Color(red: 0.94, green: 0.97, blue: 1.0))
                                        : (colorScheme == .dark ? Color(white: 0.12) : Color.white)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                                .strokeBorder(
                                    isSelected
                                        ? Color(red: 0.20, green: 0.60, blue: 1.0)
                                        : (colorScheme == .dark ? Color.white.opacity(0.12) : Color(red: 0.91, green: 0.91, blue: 0.93)),
                                    lineWidth: isSelected ? 1.6 : 0.8
                                )
                        )
                        .shadow(color: isSelected ? Color(red: 0.20, green: 0.60, blue: 1.0).opacity(colorScheme == .dark ? 0.25 : 0.10) : Color.clear, radius: 4, y: 1.5)
                    }
                    .buttonStyle(CommandQuickExpensePressStyle(reduceMotion: reduceMotion))
                }
            }
        }
    }

    private var quickReasonTagsDeck: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Language.get("AdminPOS_QuickExpense_QuickReasons", alter: "أسباب شائعة للتحديد الفوري"))
                .font(PPBeirutiFont.bold(11.5, relativeTo: .caption))
                .foregroundStyle(AdminCommandInk.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(presenter.currentCategoryItem.reasonTags, id: \.self) { tag in
                        let isApplied = presenter.descriptionText == tag
                        Button {
                            presenter.applyReasonTag(tag)
                        } label: {
                            Text(tag)
                                .font(PPBeirutiFont.medium(11.5, relativeTo: .caption))
                                .foregroundStyle(
                                    isApplied ? Color(red: 0.18, green: 0.56, blue: 0.98) : AdminSurface.primaryText
                                )
                                .multilineTextAlignment(.leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: CommandCorner.chip, style: .continuous)
                                        .fill(
                                            isApplied
                                                ? Color(red: 0.18, green: 0.56, blue: 0.98).opacity(0.12)
                                                : (colorScheme == .dark ? Color.white.opacity(0.06) : Color.white)
                                        )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: CommandCorner.chip, style: .continuous)
                                        .strokeBorder(
                                            isApplied ? Color(red: 0.18, green: 0.56, blue: 0.98).opacity(0.5) : Color(uiColor: .ppSurfaceBorder).opacity(0.25),
                                            lineWidth: 0.8
                                        )
                                )
                        }
                        .buttonStyle(CommandQuickExpensePressStyle(reduceMotion: reduceMotion))
                    }
                }
                .padding(.horizontal, 1)
                .padding(.vertical, 2)
            }
        }
    }

    private var notesInputCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Language.get("AdminPOS_QuickExpense_Notes", alter: "بيان وسبب الصرف"))
                .font(PPBeirutiFont.bold(12, relativeTo: .subheadline))
                .foregroundStyle(AdminCommandInk.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)

            HStack(spacing: 8) {
                Image(systemName: "pencil.line")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(red: 0.18, green: 0.56, blue: 0.98))

                TextField(
                    Language.get("AdminPOS_QuickExpense_NotesPlaceholder", alter: "مثال: أدوات نظافة، أكياس، عهدة نثرية، صيانة سريعة..."),
                    text: $presenter.descriptionText
                )
                .font(PPBeirutiFont.regular(13.5, relativeTo: .body))
                .foregroundStyle(AdminSurface.primaryText)
                .multilineTextAlignment(.leading)

                if !presenter.descriptionText.isEmpty {
                    Button {
                        presenter.descriptionText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 46)
            .background(
                RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.35), lineWidth: 0.8)
            )
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.14) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.35 : 0.15), lineWidth: 0.75)
        )
    }

    private var shiftFootprintPill: some View {
        HStack(spacing: 8) {
            Image(systemName: "chart.line.downtrend.xyaxis")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(coral)

            Text(Language.get("AdminPOS_QuickExpense_ShiftTotalLabel", alter: "إجمالي مصروفات اليوم") + ":")
                .font(PPBeirutiFont.regular(11.5, relativeTo: .caption))
                .foregroundStyle(AdminCommandInk.secondary)
                .multilineTextAlignment(.leading)

            Text(String(format: "%.2f %@", presenter.todayExpenseTotal, Language.get("Currency_QAR", alter: Language.isRTL() ? "ر.ق" : "QAR")))
                .font(PPBeirutiFont.bold(12, relativeTo: .subheadline))
                .foregroundStyle(coral)

            Spacer()

            Text("(\(presenter.todayExpenseCount) " + Language.get("AdminPOS_QuickExpense_ShiftCountLabel", alter: "سند") + ")")
                .font(PPBeirutiFont.medium(11, relativeTo: .caption2))
                .foregroundStyle(AdminSurface.secondaryText)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                .fill(coral.opacity(colorScheme == .dark ? 0.12 : 0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                .strokeBorder(coral.opacity(0.20), lineWidth: 0.75)
        )
    }

    private var auditAssuranceFilament: some View {
        HStack(spacing: 7) {
            Image(systemName: "shield.checkerboard")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(Color(red: 0.10, green: 0.74, blue: 0.54))

            Text(Language.get("AdminPOS_QuickExpense_VoucherAuditNotice", alter: "سند قيد فوري موثق بالرقم السري وهويتك الإدارية في السحابة"))
                .font(PPBeirutiFont.regular(11.5, relativeTo: .caption))
                .foregroundStyle(AdminCommandInk.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 8)
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(uiColor: .ppError))
            Text(message)
                .font(PPBeirutiFont.medium(12.5, relativeTo: .caption))
                .foregroundStyle(Color(uiColor: .ppError))
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }
        .padding(12)
        .background(Color(uiColor: .ppError).opacity(0.12), in: RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
        .transition(.opacity)
    }

    private var successBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(Color(red: 0.06, green: 0.78, blue: 0.56))
            Text(Language.get("AdminPOS_QuickExpense_Success", alter: "تم تسجيل المصروف وتوثيقه بنجاح"))
                .font(PPBeirutiFont.bold(13, relativeTo: .subheadline))
                .foregroundStyle(Color(red: 0.06, green: 0.78, blue: 0.56))
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }
        .padding(12)
        .background(Color(red: 0.06, green: 0.78, blue: 0.56).opacity(0.12), in: RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
        .transition(.scale.combined(with: .opacity))
    }

    private var submitActionButton: some View {
        Button {
            presenter.submitExpense {
                dismiss()
            }
        } label: {
            HStack(spacing: 8) {
                if presenter.isSubmitting {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(0.9)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .bold))
                }

                Text(Language.get("AdminPOS_QuickExpense_Confirm", alter: "اعتماد الصرف وتوثيق السند"))
                    .font(PPBeirutiFont.bold(15, relativeTo: .headline))
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                    .fill(coral)
            )
            .shadow(color: coral.opacity(0.35), radius: 8, y: 3)
        }
        .buttonStyle(CommandQuickExpensePressStyle(reduceMotion: reduceMotion))
        .disabled(presenter.isSubmitting)
        .opacity(presenter.isSubmitting ? 0.72 : 1.0)
    }

    private var viewAccountingLink: some View {
        Button {
            dismiss()
            onRoute("accounting")
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.doc.horizontal")
                    .font(.system(size: 12, weight: .semibold))
                Text(Language.get("AdminPOS_QuickExpense_ViewAccounting", alter: "فتح سجل الحسابات العام"))
                    .font(PPBeirutiFont.bold(12.5, relativeTo: .subheadline))
            }
            .foregroundStyle(AdminCommandInk.secondary)
            .padding(.vertical, 6)
        }
    }
}

// MARK: - iPad Dedicated Architecture: Widescreen Countertop Financial Studio

private struct CommandPOSQuickExpenseView_iPad: View {
    @ObservedObject var presenter: CommandPOSQuickExpensePresenter
    let currentBranchName: String
    let onRoute: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let coral = Color(red: 0.96, green: 0.44, blue: 0.30)

    var body: some View {
        NavigationView {
            ZStack {
                (colorScheme == .dark ? Color(white: 0.08) : Color(white: 0.96))
                    .ignoresSafeArea()

                HStack(alignment: .top, spacing: 20) {
                    // Left Column (58%): Active Voucher Creation Forge
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 16) {
                            // Studio Header with Active Station Pulse
                            stationHeaderCard

                            // Large Express Amount Deck with Keypad & Presets
                            amountExpressDeck

                            // 2-Column Rich Category Matrix matching media_1789251697960.png
                            categoryMatrixDeck

                            // Smart Auto-Fill Reason Grid
                            quickReasonChipsDeck

                            // Multi-Line Description Editor
                            notesEditorDeck

                            // Error Banner
                            if let error = presenter.errorMessage {
                                errorBanner(message: error)
                            }

                            // Success Confirmation
                            if presenter.showSuccessBanner {
                                successBanner
                            }

                            // Primary Authorization Action Button (⌘+Return)
                            submitActionButton
                        }
                        .padding(.vertical, 16)
                        .padding(.leading, 20)
                        .padding(.trailing, 8)
                    }
                    .frame(maxWidth: .infinity)

                    // Right Column (42%): Shift Financial Telemetry & Live Vouchers Deck
                    VStack(spacing: 14) {
                        // Live Shift Telemetry Card
                        shiftTelemetryCard

                        // Live Recent Vouchers Feed for this shift
                        recentVouchersDeck

                        // Audit & Security Seal
                        auditSealCard

                        // Full Accounting Portal Link
                        accountingWorkspacePortalButton
                    }
                    .padding(.vertical, 16)
                    .padding(.trailing, 20)
                    .padding(.leading, 8)
                    .frame(width: 350)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .bold))
                            Text(Language.get("Cancel", alter: "إلغاء"))
                                .font(PPBeirutiFont.bold(14, relativeTo: .headline))
                        }
                        .foregroundStyle(AdminSurface.secondaryText)
                    }
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        Image(systemName: "creditcard.and.123")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(coral)

                        Text(Language.get("AdminPOS_QuickExpense_SheetTitle", alter: "تسجيل مصروف وردية"))
                            .font(PPBeirutiFont.bold(17, relativeTo: .title3))
                            .foregroundStyle(AdminSurface.primaryText)

                        Text("•")
                            .foregroundStyle(AdminSurface.secondaryText)

                        Text(currentBranchName)
                            .font(PPBeirutiFont.medium(13.5, relativeTo: .subheadline))
                            .foregroundStyle(AdminCommandInk.secondary)
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Text(Language.get("AdminPOS_QuickExpense_KeyboardHint", alter: "اختصار الاعتماد: ⌘ + Return"))
                        .font(PPBeirutiFont.medium(11, relativeTo: .caption2))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
                        )
                }
            }
        }
        .navigationViewStyle(.stack)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear {
            DispatchQueue.main.async {
                presenter.loadShiftTelemetry()
            }
        }
    }

    private var stationHeaderCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                    .fill(coral.opacity(colorScheme == .dark ? 0.25 : 0.12))
                    .frame(width: 42, height: 42)

                Image(systemName: "banknote.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(coral)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Color(red: 0.10, green: 0.74, blue: 0.54))
                        .frame(width: 7, height: 7)

                    Text(Language.get("AdminPOS_QuickExpense_ActiveShiftPill", alter: "الوردية نشطة • صرف مباشر"))
                        .font(PPBeirutiFont.bold(12, relativeTo: .caption))
                        .foregroundStyle(Color(red: 0.10, green: 0.74, blue: 0.54))
                        .multilineTextAlignment(.leading)
                }

                Text(Language.get("AdminPOS_QuickExpense_SheetSubtitle", alter: "تسجيل عملية صرف فوري من صندوق الكاشير وتوثيقها تلقائياً"))
                    .font(PPBeirutiFont.regular(11.5, relativeTo: .caption))
                    .foregroundStyle(AdminCommandInk.secondary)
                    .lineLimit(1)
                    .multilineTextAlignment(.leading)
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 2) {
                Text(currentBranchName)
                    .font(PPBeirutiFont.bold(12.5, relativeTo: .subheadline))
                    .foregroundStyle(AdminSurface.primaryText)

                Text(Date(), style: .time)
                    .font(PPBeirutiFont.medium(11, relativeTo: .caption2))
                    .foregroundStyle(AdminSurface.secondaryText)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.12) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.35 : 0.15), lineWidth: 0.8)
        )
    }

    private var amountExpressDeck: some View {
        VStack(spacing: 12) {
            HStack {
                Text(Language.get("AdminPOS_QuickExpense_Amount", alter: "مبلغ المصروف (ر.ق)"))
                    .font(PPBeirutiFont.bold(13, relativeTo: .subheadline))
                    .foregroundStyle(AdminCommandInk.secondary)
                    .multilineTextAlignment(.leading)

                Spacer()

                if !presenter.amountText.isEmpty {
                    Button {
                        presenter.clearAmount()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text(Language.get("AdminPOS_QuickExpense_Clear", alter: "تفريغ"))
                                .font(PPBeirutiFont.bold(12, relativeTo: .subheadline))
                        }
                        .foregroundStyle(coral)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(coral.opacity(0.10), in: Capsule())
                    }
                    .hoverEffect(.highlight)
                }
            }

            // Hero Typographic Numeric Input Display
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                TextField("0.00", text: $presenter.amountText)
                    .font(PPBeirutiFont.bold(48, relativeTo: .largeTitle))
                    .foregroundStyle(coral)
                    .multilineTextAlignment(.center)
                    .keyboardType(.decimalPad)
                    .onChange(of: presenter.amountText) { val in
                        let clean = val.normalizedEnglishDigits(allowsDecimal: true)
                        if clean != val { presenter.amountText = clean }
                        if presenter.errorMessage != nil { presenter.errorMessage = nil }
                    }

                Text(Language.get("Currency_QAR", alter: Language.isRTL() ? "ر.ق" : "QAR"))
                    .font(PPBeirutiFont.bold(18, relativeTo: .headline))
                    .foregroundStyle(coral)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        coral.opacity(colorScheme == .dark ? 0.22 : 0.12),
                        in: Capsule()
                    )
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)

            // Rapid Denomination Presets Bar
            HStack(spacing: 8) {
                let presets: [Double] = [10, 25, 50, 100, 200, 500]
                ForEach(presets, id: \.self) { val in
                    Button {
                        presenter.addPreset(delta: val)
                    } label: {
                        HStack(spacing: 3) {
                            Text("+")
                                .font(PPBeirutiFont.bold(11, relativeTo: .caption))
                            Text(String(format: "%.0f", val))
                                .font(PPBeirutiFont.bold(13.5, relativeTo: .subheadline))
                            Text(Language.get("Currency_QAR", alter: Language.isRTL() ? "ر.ق" : "QAR"))
                                .font(PPBeirutiFont.medium(10, relativeTo: .caption2))
                        }
                        .foregroundStyle(AdminSurface.primaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(
                            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.white)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.40 : 0.20), lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(CommandQuickExpensePressStyle(reduceMotion: reduceMotion))
                    .hoverEffect(.highlight)
                }
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.13) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .strokeBorder(coral.opacity(colorScheme == .dark ? 0.40 : 0.22), lineWidth: 1.2)
        )
        .shadow(color: coral.opacity(colorScheme == .dark ? 0.20 : 0.06), radius: 10, y: 4)
    }

    private var categoryMatrixDeck: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Language.get("AdminPOS_QuickExpense_Category", alter: "التصنيف"))
                .font(PPBeirutiFont.bold(13, relativeTo: .subheadline))
                .foregroundStyle(AdminCommandInk.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)

            LazyVGrid(columns: [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10)
            ], spacing: 10) {
                ForEach(presenter.categories) { cat in
                    let isSelected = presenter.selectedCategory == cat.id
                    Button {
                        presenter.selectCategory(cat.id)
                    } label: {
                        HStack(spacing: 7) {
                            ZStack {
                                RoundedRectangle(cornerRadius: CommandCorner.chip, style: .continuous)
                                    .fill(cat.iconBgColor)
                                    .frame(width: 32, height: 32)

                                Image(systemName: cat.icon)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(cat.iconTintColor)
                            }

                            Text(cat.localizedTitle)
                                .font(PPBeirutiFont.bold(12, relativeTo: .subheadline))
                                .foregroundStyle(isSelected ? AdminSurface.primaryText : AdminSurface.primaryText.opacity(0.90))
                                .lineLimit(2)
                                .minimumScaleFactor(0.75)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 0)

                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(Color(red: 0.85, green: 0.15, blue: 0.35))
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(
                            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                                .fill(
                                    isSelected
                                        ? (colorScheme == .dark ? Color.blue.opacity(0.18) : Color(red: 0.94, green: 0.97, blue: 1.0))
                                        : (colorScheme == .dark ? Color(white: 0.12) : Color.white)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                                .strokeBorder(
                                    isSelected
                                        ? Color(red: 0.20, green: 0.60, blue: 1.0)
                                        : (colorScheme == .dark ? Color.white.opacity(0.12) : Color(red: 0.91, green: 0.91, blue: 0.93)),
                                    lineWidth: isSelected ? 1.6 : 0.8
                                )
                        )
                        .shadow(color: isSelected ? Color(red: 0.20, green: 0.60, blue: 1.0).opacity(colorScheme == .dark ? 0.25 : 0.10) : Color.clear, radius: 4, y: 1.5)
                    }
                    .buttonStyle(CommandQuickExpensePressStyle(reduceMotion: reduceMotion))
                    .hoverEffect(.lift)
                }
            }
        }
    }

    private var quickReasonChipsDeck: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Language.get("AdminPOS_QuickExpense_QuickReasons", alter: "أسباب شائعة للتحديد الفوري"))
                .font(PPBeirutiFont.bold(12, relativeTo: .caption))
                .foregroundStyle(AdminCommandInk.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presenter.currentCategoryItem.reasonTags, id: \.self) { tag in
                        let isApplied = presenter.descriptionText == tag
                        Button {
                            presenter.applyReasonTag(tag)
                        } label: {
                            Text(tag)
                                .font(PPBeirutiFont.medium(12, relativeTo: .caption))
                                .foregroundStyle(
                                    isApplied ? Color(red: 0.18, green: 0.56, blue: 0.98) : AdminSurface.primaryText
                                )
                                .multilineTextAlignment(.leading)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: CommandCorner.chip, style: .continuous)
                                        .fill(
                                            isApplied
                                                ? Color(red: 0.18, green: 0.56, blue: 0.98).opacity(0.14)
                                                : (colorScheme == .dark ? Color.white.opacity(0.07) : Color.white)
                                        )
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: CommandCorner.chip, style: .continuous)
                                        .strokeBorder(
                                            isApplied ? Color(red: 0.18, green: 0.56, blue: 0.98).opacity(0.6) : Color(uiColor: .ppSurfaceBorder).opacity(0.25),
                                            lineWidth: 0.8
                                        )
                                )
                        }
                        .buttonStyle(CommandQuickExpensePressStyle(reduceMotion: reduceMotion))
                        .hoverEffect(.highlight)
                    }
                }
            }
        }
    }

    private var notesEditorDeck: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Language.get("AdminPOS_QuickExpense_Notes", alter: "بيان وسبب الصرف"))
                    .font(PPBeirutiFont.bold(12.5, relativeTo: .subheadline))
                    .foregroundStyle(AdminCommandInk.secondary)
                    .multilineTextAlignment(.leading)

                Spacer()

                Text("\(presenter.descriptionText.count) / 250")
                    .font(PPBeirutiFont.regular(11, relativeTo: .caption2))
                    .foregroundStyle(AdminSurface.secondaryText)
            }

            HStack(spacing: 8) {
                Image(systemName: "pencil.line")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(red: 0.18, green: 0.56, blue: 0.98))

                TextField(
                    Language.get("AdminPOS_QuickExpense_NotesPlaceholder", alter: "مثال: أدوات نظافة، أكياس، عهدة نثرية، صيانة سريعة..."),
                    text: $presenter.descriptionText
                )
                .font(PPBeirutiFont.regular(14, relativeTo: .body))
                .foregroundStyle(AdminSurface.primaryText)
                .multilineTextAlignment(.leading)

                if !presenter.descriptionText.isEmpty {
                    Button {
                        presenter.descriptionText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.35), lineWidth: 0.8)
            )
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.13) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.35 : 0.15), lineWidth: 0.8)
        )
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(uiColor: .ppError))
            Text(message)
                .font(PPBeirutiFont.medium(13, relativeTo: .caption))
                .foregroundStyle(Color(uiColor: .ppError))
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }
        .padding(14)
        .background(Color(uiColor: .ppError).opacity(0.12), in: RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
        .transition(.opacity)
    }

    private var successBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(Color(red: 0.06, green: 0.78, blue: 0.56))
            Text(Language.get("AdminPOS_QuickExpense_Success", alter: "تم تسجيل المصروف وتوثيقه بنجاح"))
                .font(PPBeirutiFont.bold(14, relativeTo: .subheadline))
                .foregroundStyle(Color(red: 0.06, green: 0.78, blue: 0.56))
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)
        }
        .padding(14)
        .background(Color(red: 0.06, green: 0.78, blue: 0.56).opacity(0.12), in: RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
        .transition(.scale.combined(with: .opacity))
    }

    private var submitActionButton: some View {
        Button {
            presenter.submitExpense {
                dismiss()
            }
        } label: {
            HStack(spacing: 10) {
                if presenter.isSubmitting {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .scaleEffect(1.0)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                }

                Text(Language.get("AdminPOS_QuickExpense_Confirm", alter: "اعتماد الصرف وتوثيق السند"))
                    .font(PPBeirutiFont.bold(16, relativeTo: .headline))

                Spacer()

                Text("⌘ ↵")
                    .font(PPBeirutiFont.bold(13, relativeTo: .subheadline))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.20), in: Capsule())
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(
                RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                    .fill(coral)
            )
            .shadow(color: coral.opacity(0.35), radius: 10, y: 4)
        }
        .buttonStyle(CommandQuickExpensePressStyle(reduceMotion: reduceMotion))
        .hoverEffect(.lift)
        .keyboardShortcut(.defaultAction)
        .disabled(presenter.isSubmitting)
        .opacity(presenter.isSubmitting ? 0.72 : 1.0)
    }

    // MARK: - Right Column: Shift Telemetry & Live Vouchers Deck

    private var shiftTelemetryCard: some View {
        VStack(spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(coral)

                    Text(Language.get("AdminPOS_QuickExpense_ShiftTelemetry_Title", alter: "مؤشرات مصروفات الوردية"))
                        .font(PPBeirutiFont.bold(13, relativeTo: .subheadline))
                        .foregroundStyle(AdminSurface.primaryText)
                        .multilineTextAlignment(.leading)
                }

                Spacer()

                Text(Language.isRTL() ? "اليوم" : "Today")
                    .font(PPBeirutiFont.medium(11, relativeTo: .caption2))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule()
                            .fill(colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
                    )
            }

            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Language.get("AdminPOS_QuickExpense_ShiftTotalLabel", alter: "إجمالي مصروفات اليوم"))
                        .font(PPBeirutiFont.regular(11, relativeTo: .caption))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .multilineTextAlignment(.leading)

                    Text(String(format: "%.2f %@", presenter.todayExpenseTotal, Language.get("Currency_QAR", alter: Language.isRTL() ? "ر.ق" : "QAR")))
                        .font(PPBeirutiFont.bold(22, relativeTo: .title2))
                        .foregroundStyle(coral)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 3) {
                    Text(Language.get("AdminPOS_QuickExpense_ShiftCountLabel", alter: "عدد السندات"))
                        .font(PPBeirutiFont.regular(11, relativeTo: .caption))
                        .foregroundStyle(AdminSurface.secondaryText)

                    Text("\(presenter.todayExpenseCount)")
                        .font(PPBeirutiFont.bold(22, relativeTo: .title2))
                        .foregroundStyle(AdminSurface.primaryText)
                }
            }
            .padding(.top, 4)

            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.shield")
                    .font(.system(size: 11))
                    .foregroundStyle(Color(red: 0.98, green: 0.60, blue: 0.18))

                Text(Language.get("AdminPOS_QuickExpense_EstimatedDrawer", alter: "الصرف يخفّض رصيد الخزينة النقدية فوراً"))
                    .font(PPBeirutiFont.regular(11, relativeTo: .caption))
                    .foregroundStyle(AdminCommandInk.secondary)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.12) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.35 : 0.15), lineWidth: 0.8)
        )
    }

    private var recentVouchersDeck: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(Language.get("AdminPOS_QuickExpense_RecentVouchers", alter: "آخر سندات مصروف مسجلة بالفرع"))
                    .font(PPBeirutiFont.bold(12.5, relativeTo: .subheadline))
                    .foregroundStyle(AdminSurface.primaryText)
                    .multilineTextAlignment(.leading)

                Spacer()

                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(AdminSurface.secondaryText)
            }

            if presenter.recentVouchers.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 26))
                        .foregroundStyle(AdminSurface.secondaryText.opacity(0.6))
                        .padding(.top, 8)

                    Text(Language.get("AdminPOS_QuickExpense_NoRecentVouchers", alter: "لم تُسجل مصروفات في وردية اليوم حتى الآن"))
                        .font(PPBeirutiFont.regular(11.5, relativeTo: .caption))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 8)
                }
                .frame(maxWidth: .infinity)
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                        .fill(colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.02))
                )
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 8) {
                        ForEach(presenter.recentVouchers, id: \.expenseID) { voucher in
                            HStack(spacing: 10) {
                                ZStack {
                                    Circle()
                                        .fill(coral.opacity(0.12))
                                        .frame(width: 28, height: 28)

                                    Image(systemName: "arrow.down.right")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(coral)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(voucher.desc.isEmpty ? voucher.category : voucher.desc)
                                        .font(PPBeirutiFont.bold(12, relativeTo: .caption))
                                        .foregroundStyle(AdminSurface.primaryText)
                                        .lineLimit(1)
                                        .multilineTextAlignment(.leading)

                                    if let created = voucher.createdAt {
                                        Text(created, style: .time)
                                            .font(PPBeirutiFont.regular(10.5, relativeTo: .caption2))
                                            .foregroundStyle(AdminSurface.secondaryText)
                                    }
                                }

                                Spacer()

                                Text(String(format: "%.2f %@", voucher.amount, Language.get("Currency_QAR", alter: Language.isRTL() ? "ر.ق" : "QAR")))
                                    .font(PPBeirutiFont.bold(13, relativeTo: .subheadline))
                                    .foregroundStyle(coral)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                                    .fill(colorScheme == .dark ? Color.white.opacity(0.05) : Color.white)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.25), lineWidth: 0.6)
                            )
                        }
                    }
                }
                .frame(maxHeight: 190)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.12) : Color.white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.35 : 0.15), lineWidth: 0.8)
        )
    }

    private var auditSealCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 16))
                .foregroundStyle(Color(red: 0.10, green: 0.74, blue: 0.54))

            Text(Language.get("AdminPOS_QuickExpense_VoucherAuditNotice", alter: "سند قيد فوري موثق بالرقم السري وهويتك الإدارية في السحابة"))
                .font(PPBeirutiFont.regular(11, relativeTo: .caption))
                .foregroundStyle(AdminCommandInk.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                .fill(Color(red: 0.10, green: 0.74, blue: 0.54).opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                .strokeBorder(Color(red: 0.10, green: 0.74, blue: 0.54).opacity(0.20), lineWidth: 0.8)
        )
    }

    private var accountingWorkspacePortalButton: some View {
        Button {
            dismiss()
            onRoute("accounting")
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.doc.horizontal.fill")
                    .font(.system(size: 13))

                Text(Language.get("AdminPOS_QuickExpense_ViewAccounting", alter: "فتح سجل الحسابات العام"))
                    .font(PPBeirutiFont.bold(13, relativeTo: .subheadline))

                Spacer()

                Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(AdminSurface.primaryText)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.white)
            )
            .overlay(
                RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.35), lineWidth: 0.8)
            )
        }
        .buttonStyle(CommandQuickExpensePressStyle(reduceMotion: reduceMotion))
        .hoverEffect(.highlight)
    }
}

// MARK: - Adaptive Studio Container Dispatcher

private struct CommandPOSQuickExpenseSheet: View {
    let currentBranchName: String
    let onRoute: (String) -> Void

    @StateObject private var presenter = CommandPOSQuickExpensePresenter()
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        Group {
            if horizontalSizeClass == .regular && UIDevice.current.userInterfaceIdiom == .pad {
                CommandPOSQuickExpenseView_iPad(
                    presenter: presenter,
                    currentBranchName: currentBranchName,
                    onRoute: onRoute
                )
            } else {
                CommandPOSQuickExpenseView_iPhone(
                    presenter: presenter,
                    currentBranchName: currentBranchName,
                    onRoute: onRoute
                )
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }
}

// MARK: - Station 2 (iPad): Dedicated Add New Expense Console (Companion Card 2)

// MARK: - Inventory Living Catalog (Deck 2)

private struct CommandStockDeck: View {
    let signals: [AdminCommandOrbitSignal]
    var isRegular: Bool = false
    var isLandscape: Bool = false
    var containerWidth: CGFloat = 0
    let onRoute: (String) -> Void

    @ObservedObject private var branchStore = BranchContextStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The live signal projection exposes category-specific low-stock counts for
    // accessories and pharmacy. Never reuse one category's count as another's.
    private var accessoriesSignal: AdminCommandOrbitSignal? {
        signals.first { $0.id.contains("accessor") }
    }

    private var medicinesSignal: AdminCommandOrbitSignal? {
        signals.first {
            $0.id.contains("medicine") || $0.id.contains("pharmacy") || $0.id.contains("drug")
        }
    }

    private func lowStockCount(_ signal: AdminCommandOrbitSignal?) -> Int? {
        guard let count = signal?.count, count > 0 else { return nil }
        return count
    }

    private var currentBranchName: String {
        let name = branchStore.currentBranchDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty ? name : Language.get("Branch_Scope_Active", alter: "الفرع الحالي")
    }

    private var lowStockLabel: String {
        Language.get("Stock_LowStock_Label", alter: "مخزون منخفض")
    }

    private var heroColumnWidth: CGFloat {
        let proposed = containerWidth > 0 ? containerWidth * 0.34 : 232
        return min(max(proposed, 232), isLandscape ? 300 : 268)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AdminSectionSpacing.headerToContent(isRegular: isRegular)) {
            AdminSectionHeader(
                title: Language.get("Stock_Section_Title", alter: "المخزون والكتالوج"),
                subtitle: Language.get("Stock_Section_Subtitle", alter: "اختر القسم الذي تريد إدارته في هذا الفرع"),
                eyebrow: Language.get("Stock_SectionEyebrow", alter: "المخزون والكتالوج"),
                symbol: "shippingbox.fill",
                themeColor: AdminSurface.primary,
                state: .normal,
                isRegular: isRegular
            ) {
                branchScopePill
            }

            stockSurface
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var branchScopePill: some View {
        HStack(spacing: 6) {
            Image(systemName: "building.2")
                .font(.system(size: 10.5, weight: .semibold))
                .accessibilityHidden(true)

            Text(currentBranchName)
                .font(Font.custom("Beiruti-Medium", size: 11, relativeTo: .caption))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(AdminCommandInk.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: isRegular ? 190 : 142, alignment: .trailing)
        .background(
            Color(uiColor: .ppBackgroundSecondary),
            in: Capsule(style: .continuous)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.7), lineWidth: 0.6)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(Language.get("Stock_Branch_Context", alter: "الفرع الحالي")))
        .accessibilityValue(Text(currentBranchName))
    }

    private var stockSurface: some View {
        Group {
            if isRegular {
                HStack(alignment: .center, spacing: 14) {
                    livePetsFeature(isRegular: true)
                        .frame(width: heroColumnWidth)

                    Rectangle()
                        .fill(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.8 : 0.72))
                        .frame(width: 0.7)
                        .padding(.vertical, 12)
                        .accessibilityHidden(true)

                    categoryIndex
                        .frame(maxWidth: .infinity, minHeight: 344, alignment: .center)
                        .padding(.vertical, 8)
                }
            } else {
                VStack(spacing: 8) {
                    livePetsFeature(isRegular: false)

                    Rectangle()
                        .fill(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.8 : 0.72))
                        .frame(height: 0.7)
                        .padding(.horizontal, 12)
                        .accessibilityHidden(true)

                    categoryIndex
                }
            }
        }
        .padding(12)
        .background(
            Color(uiColor: .ppElevatedSurface),
            in: RoundedRectangle(cornerRadius: CommandCorner.container, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.container, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.9 : 0.72), lineWidth: 0.75)
        )
        .frame(maxWidth: .infinity)
    }

    private func livePetsFeature(isRegular: Bool) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onRoute("stockSector:livePets")
        } label: {
            Group {
                if isRegular {
                    VStack(alignment: .leading, spacing: 14) {
                        livePetsAnimation
                            .frame(width: 176, height: 176)
                            .frame(maxWidth: .infinity)

                        livePetsCopy

                        Spacer(minLength: 4)

                        HStack {
                            Spacer(minLength: 0)
                            Image(systemName: Language.isRTL() ? "arrow.left" : "arrow.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AdminSurface.primary)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 344, alignment: .topLeading)
                } else {
                    HStack(spacing: 12) {
                        livePetsAnimation
                            .frame(width: 128, height: 128)

                        livePetsCopy
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AdminSurface.primary)
                            .padding(.horizontal, 2)
                            .accessibilityHidden(true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 148)
                }
            }
            .background(
                AdminSurface.primary.opacity(colorScheme == .dark ? 0.14 : 0.065),
                in: RoundedRectangle(cornerRadius: CommandCorner.hero, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: CommandCorner.hero, style: .continuous))
        }
        .buttonStyle(
            CommandStockCardPressStyle(
                cornerRadius: CommandCorner.hero,
                reduceMotion: reduceMotion
            )
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            Text(Language.get("Stock_LivePets_Title", alter: "الحيوانات الحية"))
        )
        .accessibilityValue(
            Text(Language.get("Stock_LivePets_Subtitle", alter: "الطيور، القطط، الكلاب، السجلات والشرائح"))
        )
        .accessibilityHint(
            Text(Language.get("Stock_OpenCategory_Hint", alter: "افتح قسم المخزون هذا"))
        )
    }

    private var livePetsCopy: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(AdminSurface.primary)
                    .frame(width: 5, height: 5)

                Text(Language.get("Stock_Category_LivePets", alter: "حيوانات حية"))
                    .font(Font.custom("Beiruti-Bold", size: 10.5, relativeTo: .caption2))
                    .foregroundStyle(AdminSurface.primary)
            }

            Text(Language.get("Stock_LivePets_Title", alter: "الحيوانات الحية"))
                .font(Font.custom("Beiruti-Bold", size: 18, relativeTo: .headline))
                .foregroundStyle(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)

            Text(Language.get("Stock_LivePets_Subtitle", alter: "الطيور، القطط، الكلاب، السجلات والشرائح"))
                .font(Font.custom("Beiruti-Regular", size: 12.5, relativeTo: .subheadline))
                .foregroundStyle(AdminCommandInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Existing Loader cat Firebase Lottie, kept at its original loop and speed.
    /// The static paw remains visible during remote loading or when Reduce Motion is enabled.
    private var livePetsAnimation: some View {
        GeometryReader { proxy in
            let available = min(proxy.size.width, proxy.size.height)
            let cap: CGFloat = isRegular ? 92 : 64
            let baseSize = max(30, min(available / 1.5, cap))
            let lottieSize = baseSize * 3.25

            ZStack {
                Circle()
                    .fill(AdminSurface.primary.opacity(colorScheme == .dark ? 0.17 : 0.10))
                    .frame(width: baseSize * 1.4, height: baseSize * 1.4)

                Image(systemName: "pawprint.fill")
                    .font(.system(size: max(25, baseSize * 0.58), weight: .semibold))
                    .foregroundStyle(AdminSurface.primary.opacity(reduceMotion ? 0.82 : 0.18))

                if !reduceMotion {
                    PPLottieFirebaseView(
                        fileName: "Loader cat",
                        loop: true,
                        speed: 0.35,
                        contentMode: .scaleAspectFit
                    )
                    .frame(width: lottieSize, height: lottieSize)
                    .offset(y: -4)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private var categoryIndex: some View {
        VStack(spacing: 0) {
            categoryRow(
                title: Language.get("Stock_Accessories_Title", alter: "المخزون والإكسسوارات"),
                subtitle: Language.get("Stock_Accessories_Subtitle", alter: "الأطواق، الألعاب، ومستلزمات العناية والرعاية"),
                symbol: "archivebox.fill",
                lowStockCount: lowStockCount(accessoriesSignal),
                route: "stockSector:accessories"
            )

            categoryDivider

            categoryRow(
                title: Language.get("Stock_Food_Title", alter: "الأغذية والتغذية"),
                subtitle: Language.get("Stock_Food_Subtitle", alter: "الأغذية الجافة، الرطبة، المكملات والمكافآت"),
                symbol: "leaf.fill",
                lowStockCount: nil,
                route: "stockSector:food"
            )

            categoryDivider

            categoryRow(
                title: Language.get("Stock_Medicines_Title", alter: "الأدوية ومنتجات العناية"),
                subtitle: Language.get("Stock_Medicines_Subtitle", alter: "الأدوية ومستحضرات العناية، الوصفات، والتشغيلات والصلاحية"),
                symbol: "cross.case.fill",
                lowStockCount: lowStockCount(medicinesSignal),
                route: "stockSector:medicines"
            )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var categoryDivider: some View {
        Rectangle()
            .fill(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.78 : 0.66))
            .frame(height: 0.65)
            .padding(.leading, 58)
            .padding(.vertical, 2)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func lowStockIndicator(_ count: Int?) -> some View {
        if let count = count, count > 0 {
            HStack(spacing: 4) {
                Text(count.formatted(.number))
                    .font(.caption2.weight(.bold).monospacedDigit())

                Text(lowStockLabel)
                    .font(Font.custom("Beiruti-Bold", size: 10.5, relativeTo: .caption2))
            }
            .foregroundStyle(Color(uiColor: .ppWarning))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                Color(uiColor: .ppWarning).opacity(colorScheme == .dark ? 0.16 : 0.10),
                in: Capsule(style: .continuous)
            )
            .fixedSize()
        }
    }

    private func categoryRow(
        title: String,
        subtitle: String,
        symbol: String,
        lowStockCount: Int?,
        route: String
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onRoute(route)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                        .fill(AdminSurface.primary.opacity(colorScheme == .dark ? 0.15 : 0.075))

                    Image(systemName: symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AdminSurface.primary)
                        .symbolRenderingMode(.hierarchical)
                }
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title)
                            .font(Font.custom("Beiruti-Bold", size: 15, relativeTo: .headline))
                            .foregroundStyle(AdminSurface.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(1)

                        Spacer(minLength: 0)

                        lowStockIndicator(lowStockCount)
                    }

                    Text(subtitle)
                        .font(Font.custom("Beiruti-Regular", size: 12, relativeTo: .caption))
                        .foregroundStyle(AdminCommandInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AdminCommandInk.secondary.opacity(0.72))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: isRegular ? 84 : 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            CommandStockCardPressStyle(
                cornerRadius: CommandCorner.tile,
                reduceMotion: reduceMotion
            )
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(
            Text(
                lowStockCount.map { $0.formatted(.number) + " " + lowStockLabel } ?? subtitle
            )
        )
        .accessibilityHint(
            Text(Language.get("Stock_OpenCategory_Hint", alter: "افتح قسم المخزون هذا"))
        )
    }
}

private struct CommandStockCardPressStyle: ButtonStyle {
    let cornerRadius: CGFloat
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(
                configuration.isPressed && !reduceMotion && UIDevice.current.userInterfaceIdiom != .pad
                    ? 0.992
                    : 1
            )
            .opacity(configuration.isPressed ? 0.9 : 1)
            .background(
                configuration.isPressed
                    ? Color(uiColor: .ppPrimaryShiner).opacity(0.26)
                    : Color.clear,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .animation(
                reduceMotion ? nil : .easeOut(duration: 0.14),
                value: configuration.isPressed
            )
    }

}


// MARK: - Operations Launchpad (Deck 3)

private struct CommandQuickActionItem: Identifiable, Hashable {
    let id: String
    let tag: String
    let title: String
    let subtitle: String
    let symbolName: String
    let accent: Color
    let badgeCount: Int?
    let isLive: Bool
    var isCustomAsset: Bool = false

    init(
        id: String,
        tag: String,
        title: String,
        subtitle: String,
        symbolName: String,
        accent: Color,
        badgeCount: Int?,
        isLive: Bool,
        isCustomAsset: Bool = false
    ) {
        self.id = id
        self.tag = tag
        self.title = title
        self.subtitle = subtitle
        self.symbolName = symbolName
        self.accent = accent
        self.badgeCount = badgeCount
        self.isLive = isLive
        self.isCustomAsset = isCustomAsset
    }
}

private struct CommandQuickActionIcon: View {
    let symbolName: String
    let accent: Color
    let size: CGFloat
    var isCustomAsset: Bool = false
    var weight: Font.Weight = .semibold

    init(symbolName: String, accent: Color, size: CGFloat, isCustomAsset: Bool = false, weight: Font.Weight = .semibold) {
        self.symbolName = symbolName
        self.accent = accent
        self.size = size
        self.isCustomAsset = isCustomAsset
        self.weight = weight
    }

    init(item: CommandQuickActionItem, size: CGFloat, weight: Font.Weight = .semibold) {
        self.symbolName = item.symbolName
        self.accent = item.accent
        self.size = size
        self.isCustomAsset = item.isCustomAsset
        self.weight = weight
    }

    var body: some View {
        let cleanName = symbolName.replacingOccurrences(of: ".png", with: "")
        if isCustomAsset || UIImage(named: cleanName) != nil || UIImage(named: symbolName) != nil {
            Image(cleanName)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .foregroundStyle(accent)
        } else {
            Image(systemName: symbolName)
                .font(.system(size: size, weight: weight))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(accent)
        }
    }
}

// MARK: - AXIOM OMEGA iPad operations grid

private struct CommandTabletQuickActionTile: View {
    let item: CommandQuickActionItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 12) {
                CommandQuickActionIcon(item: item, size: 21)
                    .frame(width: 46, height: 46)
                    .background(item.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(AdminType.calloutBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.subtitle)
                        .font(AdminType.caption)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let count = item.badgeCount, count > 0 {
                    Text(count.formatted())
                        .font(AdminType.calloutBold)
                        .monospacedDigit()
                        .foregroundStyle(AdminSurface.primaryText)
                        .padding(.horizontal, 9)
                        .frame(minWidth: 34, minHeight: 30)
                        .background(item.accent.opacity(0.12), in: Capsule())
                } else if item.isLive {
                    Circle().fill(item.accent).frame(width: 8, height: 8)
                        .accessibilityLabel(Language.get("AdminQuickActions_Live", alter: "Live"))
                }
                Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 82, alignment: .leading)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .strokeBorder(AdminSurface.hairline.opacity(0.65), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        }
        .buttonStyle(CommandHeaderPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityValue(item.subtitle + (item.badgeCount.map { ", \($0)" } ?? ""))
        .accessibilityHint(Language.get("AdminCommandCenter_OpenHint", alter: "Opens this workspace"))
        .accessibilityIdentifier("admin.quickActions.ipad.\(item.id)")
    }
}

private struct CommandTabletQuickActionGrid: View {
    let signals: [AdminCommandOrbitSignal]
    let canOpenServices: Bool
    let containerWidth: CGFloat
    let onRoute: (String) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var items: [CommandQuickActionItem] {
        let fulfillment = signals.first { $0.id.contains("fulfillment") }
        let delivery = signals.first { $0.id.contains("delivery") }
        let services = signals.first { $0.id == "services" }
        let users = signals.first { $0.id.contains("user") }
        return [
            CommandQuickActionItem(id: "fulfillment", tag: "fulfillment",
                title: Language.get("AdminQuickActions_Fulfillment", alter: "Fulfillment"),
                subtitle: Language.get("AdminQuickActions_Fulfillment_Subtitle", alter: "Process and prepare"),
                symbolName: "shippingbox.fill", accent: Color(red: 0.96, green: 0.55, blue: 0.12),
                badgeCount: (fulfillment?.count ?? 0) > 0 ? fulfillment?.count : nil, isLive: fulfillment?.isLive ?? false),
            CommandQuickActionItem(id: "delivery", tag: "delivery",
                title: Language.get("AdminQuickActions_Delivery", alter: "Delivery"),
                subtitle: Language.get("AdminQuickActions_Delivery_Subtitle", alter: "Assign and track"),
                symbolName: "truck.box.fill", accent: Color(red: 0.14, green: 0.54, blue: 0.98),
                badgeCount: (delivery?.count ?? 0) > 0 ? delivery?.count : nil, isLive: delivery?.isLive ?? false),
            CommandQuickActionItem(id: "services", tag: "services",
                title: Language.get("AdminQuickActions_Services", alter: "Services"),
                subtitle: Language.get("AdminQuickActions_Services_Subtitle", alter: "Plans and offers"),
                symbolName: "cross.case.fill", accent: Color(uiColor: .ppQuickActionServices),
                badgeCount: (services?.count ?? 0) > 0 ? services?.count : nil, isLive: services?.isLive ?? false),
            CommandQuickActionItem(id: "usersList", tag: "usersList",
                title: Language.get("AdminQuickActions_Users", alter: "Customers"),
                subtitle: Language.get("AdminQuickActions_Users_Subtitle", alter: "Accounts and access"),
                symbolName: "person.2.fill", accent: Color(red: 0.05, green: 0.60, blue: 0.56),
                badgeCount: (users?.count ?? 0) > 0 ? users?.count : nil, isLive: users?.isLive ?? false),
            CommandQuickActionItem(id: "audit", tag: "audit",
                title: Language.get("AdminQuickActions_Audit", alter: "Audit trail"),
                subtitle: Language.get("AdminQuickActions_Audit_Subtitle", alter: "Oversight and security"),
                symbolName: "lock.shield.fill", accent: Color(red: 0.35, green: 0.40, blue: 0.52),
                badgeCount: nil, isLive: false)
        ].filter { $0.tag != "services" || canOpenServices }
    }

    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : (containerWidth >= 980 ? 3 : 2)
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            AdminSectionHeader(
                title: Language.get("AdminQuickActions_SectionTitle", alter: "Field operations"),
                subtitle: Language.get("AdminQuickActions_SectionDetail", alter: "Direct access to the teams and workflows that move the day forward."),
                eyebrow: Language.get("AdminQuickActions_SectionEyebrow", alter: "OPERATIONS"),
                symbol: "square.grid.2x2",
                themeColor: AdminSurface.primary,
                state: .normal,
                isRegular: true
            )
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(items) { item in
                    CommandTabletQuickActionTile(item: item) { onRoute(item.tag) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("admin.quickActions.ipad.grid")
    }
}

private struct CommandLaunchpadGridTile: View {
    let item: CommandQuickActionItem
    let isWide: Bool
    var compactSingleLine: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var hasActiveCount: Bool {
        (item.badgeCount ?? 0) > 0
    }

    private var cornerRadius: CGFloat { 21 }

    private var badgeInk: Color {
        if contrast == .increased { return AdminSurface.primaryText }
        if colorScheme == .dark { return item.accent }
        switch item.tag {
        case "payments": return Color(red: 0.06, green: 0.45, blue: 0.34)
        case "delivery": return Color(red: 0.08, green: 0.40, blue: 0.78)
        case "fulfillment": return Color(red: 0.72, green: 0.38, blue: 0.04)
        default: return AdminSurface.primaryText
        }
    }

    private var surfaceWash: LinearGradient {
        let topOpacity: Double = colorScheme == .dark ? 0.11 : 0.06
        return LinearGradient(
            colors: [item.accent.opacity(contrast == .increased ? 0.0 : topOpacity), AdminSurface.surface],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var borderColor: Color {
        if contrast == .increased { return AdminSurface.primaryText.opacity(0.45) }
        if hasActiveCount {
            return item.accent.opacity(colorScheme == .dark ? 0.34 : 0.24)
        }
        return AdminSurface.hairline.opacity(0.75)
    }

    private var iconPlate: some View {
        let side: CGFloat = isWide ? 46 : 40
        let iconSize: CGFloat = isWide ? 21 : 19
        let radius: CGFloat = isWide ? 15 : 13
        return CommandQuickActionIcon(item: item, size: iconSize)
            .frame(width: side, height: side)
            .background(
                item.accent.opacity(colorScheme == .dark ? 0.18 : 0.12),
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(item.accent.opacity(colorScheme == .dark ? 0.28 : 0.18), lineWidth: 0.8)
                    .allowsHitTesting(false)
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var telemetryBadge: some View {
        if let count = item.badgeCount, count > 0 {
            Text(count.formatted())
                .font(AdminType.calloutBold)
                .monospacedDigit()
                .foregroundStyle(badgeInk)
                .padding(.horizontal, 10)
                .frame(minWidth: 34, minHeight: 28)
                .background(
                    item.accent.opacity(colorScheme == .dark ? 0.20 : 0.13),
                    in: Capsule()
                )
                .fixedSize()
        } else if item.isLive {
            HStack(spacing: 5) {
                Circle()
                    .fill(item.accent)
                    .frame(width: 7, height: 7)
                Text(Language.get("AdminQuickActions_Live", alter: "مباشر"))
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(badgeInk)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .background(
                item.accent.opacity(colorScheme == .dark ? 0.18 : 0.11),
                in: Capsule()
            )
            .fixedSize()
        }
    }

    private var forwardChevron: some View {
        Image(systemName: "chevron.forward")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(AdminSurface.secondaryText.opacity(0.85))
            .accessibilityHidden(true)
    }

    private var accessibilityValueText: String {
        var parts = [item.subtitle]
        if let count = item.badgeCount, count > 0 {
            parts.append(count.formatted())
        } else if item.isLive {
            parts.append(Language.get("AdminQuickActions_Live", alter: "مباشر"))
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var tileBody: some View {
        if isWide && !dynamicTypeSize.isAccessibilitySize {
            HStack(alignment: .center, spacing: 12) {
                iconPlate
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(AdminType.headlineBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.subtitle)
                        .font(AdminType.caption)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 7) {
                    telemetryBadge
                    forwardChevron
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .leading)
        } else {
            let singleLine = compactSingleLine && !dynamicTypeSize.isAccessibilitySize
            VStack(alignment: .leading, spacing: singleLine ? 9 : 11) {
                HStack(alignment: .center, spacing: 8) {
                    iconPlate
                    Spacer(minLength: 4)
                    telemetryBadge
                }

                VStack(alignment: .leading, spacing: singleLine ? 2 : 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(item.title)
                            .font(AdminType.calloutBold)
                            .foregroundStyle(AdminSurface.primaryText)
                            .lineLimit(singleLine ? 1 : nil)
                            .minimumScaleFactor(singleLine ? 0.9 : 1.0)
                            .truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: !singleLine)
                        Spacer(minLength: 2)
                        forwardChevron
                    }
                    Text(item.subtitle)
                        .font(AdminType.caption)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .lineLimit(singleLine ? 1 : nil)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: !singleLine)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

                if !singleLine {
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, singleLine ? 12 : 13)
            .frame(maxWidth: .infinity, minHeight: singleLine ? nil : (dynamicTypeSize.isAccessibilitySize ? 116 : 128), maxHeight: .infinity, alignment: .topLeading)
        }
    }

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            tileBody
                .background(AdminSurface.surface)
                .background(surfaceWash)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: contrast == .increased ? 1.2 : 0.85)
                        .allowsHitTesting(false)
                }
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(CommandHeaderPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.title))
        .accessibilityValue(Text(accessibilityValueText))
        .accessibilityHint(Language.get("AdminCommandCenter_OpenHint", alter: "Opens this workspace"))
        .accessibilityIdentifier("admin.paymentsDelivery.\(item.id)")
    }
}

private struct CommandKPITrayCellPressStyle: ButtonStyle {
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? accent.opacity(0.08) : Color.clear)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private struct CommandLaunchpadKPITrayCell: View {
    let item: CommandQuickActionItem
    let stacked: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var hasActiveCount: Bool {
        (item.badgeCount ?? 0) > 0
    }

    private var accessibilityValueText: String {
        var parts = [item.subtitle]
        if let count = item.badgeCount, count > 0 {
            parts.append(count.formatted())
        } else if item.isLive {
            parts.append(Language.get("AdminQuickActions_Live", alter: "مباشر"))
        }
        return parts.joined(separator: ", ")
    }

    private var iconPlate: some View {
        CommandQuickActionIcon(item: item, size: 19)
            .frame(width: 38, height: 38)
            .background(
                item.accent.opacity(colorScheme == .dark ? 0.18 : 0.12),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(item.accent.opacity(colorScheme == .dark ? 0.28 : 0.16), lineWidth: 0.75)
                    .allowsHitTesting(false)
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var kpiValue: some View {
        if let count = item.badgeCount, count > 0 {
            Text(count.formatted())
                .font(AdminType.title2Bold)
                .monospacedDigit()
                .foregroundStyle(AdminSurface.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        } else if item.isLive {
            HStack(spacing: 5) {
                Circle()
                    .fill(item.accent)
                    .frame(width: 7, height: 7)
                Text("0")
                    .font(AdminType.title2Bold)
                    .monospacedDigit()
                    .foregroundStyle(AdminSurface.primaryText)
            }
        } else {
            Text("—")
                .font(AdminType.title2Bold)
                .monospacedDigit()
                .foregroundStyle(AdminSurface.secondaryText)
        }
    }

    @ViewBuilder private var cellContent: some View {
        if stacked {
            HStack(alignment: .center, spacing: 12) {
                iconPlate
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(AdminType.calloutBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.subtitle)
                        .font(AdminType.caption)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                kpiValue
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        } else {
            VStack(alignment: .center, spacing: 6) {
                iconPlate
                kpiValue
                    .frame(minHeight: 28)
                Text(item.title)
                    .font(AdminType.captionBold)
                    .foregroundStyle(contrast == .increased ? AdminSurface.primaryText : AdminSurface.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.center)
                Capsule()
                    .fill(item.accent.opacity(hasActiveCount ? 0.85 : 0.35))
                    .frame(width: 24, height: 3)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            cellContent
                .contentShape(Rectangle())
        }
        .buttonStyle(CommandKPITrayCellPressStyle(accent: item.accent))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.title))
        .accessibilityValue(Text(accessibilityValueText))
        .accessibilityHint(Language.get("AdminCommandCenter_OpenHint", alter: "Opens this workspace"))
        .accessibilityIdentifier("admin.paymentsDelivery.\(item.id)")
    }
}

private struct CommandLaunchpadKPITray: View {
    let items: [CommandQuickActionItem]
    let onRoute: (String) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast

    private var stacked: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    private var cornerRadius: CGFloat { 22 }

    var body: some View {
        Group {
            if stacked {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Rectangle()
                                .fill(AdminSurface.hairline.opacity(0.65))
                                .frame(height: 0.75)
                                .accessibilityHidden(true)
                        }
                        CommandLaunchpadKPITrayCell(item: item, stacked: true) {
                            onRoute(item.tag)
                        }
                    }
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Rectangle()
                                .fill(AdminSurface.hairline.opacity(0.65))
                                .frame(width: 0.75)
                                .accessibilityHidden(true)
                        }
                        CommandLaunchpadKPITrayCell(item: item, stacked: false) {
                            onRoute(item.tag)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(
                    contrast == .increased ? AdminSurface.primaryText.opacity(0.45) : AdminSurface.hairline.opacity(0.65),
                    lineWidth: contrast == .increased ? 1.2 : 0.8
                )
                .allowsHitTesting(false)
        }
        .accessibilityIdentifier("admin.paymentsDelivery.kpiTray")
    }
}

private struct CommandPaymentsDeliveryLaunchpad: View {
    let canOpenPayments: Bool
    let canOpenDelivery: Bool
    let canOpenFulfillment: Bool
    let signals: [AdminCommandOrbitSignal]
    let containerWidth: CGFloat
    let isTablet: Bool
    let onRoute: (String) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var items: [CommandQuickActionItem] {
        let paymentSignal = signals.first { $0.id.contains("payment") }
        let deliverySignal = signals.first { $0.id.contains("delivery") }
        let fulfillmentSignal = signals.first { $0.id.contains("fulfillment") }
        var result: [CommandQuickActionItem] = []

        if canOpenPayments {
            result.append(CommandQuickActionItem(
                id: "launchPayments",
                tag: "payments",
                title: Language.get("PaymentMgmt_Dashboard_Title", alter: "Orders Management"),
                subtitle: Language.get("PaymentMgmt_Subtitle_Short", alter: "Transactions, settlement, and auditing"),
                symbolName: "creditcard.fill",
                accent: Color(red: 0.08, green: 0.57, blue: 0.43),
                badgeCount: (paymentSignal?.count ?? 0) > 0 ? paymentSignal?.count : nil,
                isLive: paymentSignal?.isLive ?? false
            ))
        }

        if canOpenDelivery {
            result.append(CommandQuickActionItem(
                id: "launchDeliveryCompanies",
                tag: "delivery",
                title: Language.get("AdminCommandCenter_Launchpad_DeliveryCompanies", alter: "Delivery companies"),
                subtitle: Language.get("AdminCommandCenter_Launchpad_DeliveryCompanies_Subtitle", alter: "Company delivery queues and driver assignments"),
                symbolName: "truck.box.fill",
                accent: Color(red: 0.14, green: 0.54, blue: 0.98),
                badgeCount: (deliverySignal?.count ?? 0) > 0 ? deliverySignal?.count : nil,
                isLive: deliverySignal?.isLive ?? false
            ))
        }

        if canOpenFulfillment {
            result.append(CommandQuickActionItem(
                id: "launchFulfillment",
                tag: "fulfillment",
                title: Language.get("Fulfillment_Title", alter: "Fulfillment Orders"),
                subtitle: Language.get("AdminCommandCenter_Launchpad_Fulfillment_Subtitle", alter: "Prepare orders and manage fulfillment"),
                symbolName: "shippingbox.fill",
                accent: Color(red: 0.96, green: 0.55, blue: 0.12),
                badgeCount: (fulfillmentSignal?.count ?? 0) > 0 ? fulfillmentSignal?.count : nil,
                isLive: fulfillmentSignal?.isLive ?? false
            ))
        }

        return result
    }

    private var gridSpacing: CGFloat { 12 }

    private var usesSingleColumnReflow: Bool {
        dynamicTypeSize.isAccessibilitySize || (containerWidth > 0 && containerWidth < 330)
    }

    private var usesThreeColumnBand: Bool {
        !usesSingleColumnReflow && (isTablet || containerWidth >= 680) && items.count == 3
    }

    @ViewBuilder
    private var tabletGridContent: some View {
        if usesSingleColumnReflow || items.count == 1 {
            VStack(spacing: gridSpacing) {
                ForEach(items) { item in
                    CommandLaunchpadGridTile(item: item, isWide: !usesSingleColumnReflow) {
                        onRoute(item.tag)
                    }
                }
            }
        } else if usesThreeColumnBand || items.count == 2 {
            HStack(alignment: .top, spacing: gridSpacing) {
                ForEach(items) { item in
                    CommandLaunchpadGridTile(item: item, isWide: false) {
                        onRoute(item.tag)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: gridSpacing) {
                if let lead = items.first {
                    CommandLaunchpadGridTile(item: lead, isWide: true) {
                        onRoute(lead.tag)
                    }
                }
                HStack(alignment: .top, spacing: gridSpacing) {
                    ForEach(Array(items.dropFirst())) { item in
                        CommandLaunchpadGridTile(item: item, isWide: false, compactSingleLine: true) {
                            onRoute(item.tag)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: AdminSectionSpacing.headerToContent(isRegular: isTablet)) {
                AdminSectionHeader(
                    title: Language.get("AdminCommandCenter_Launchpad_Title", alter: "Payments & Delivery"),
                    subtitle: Language.get("AdminCommandCenter_Launchpad_Detail", alter: "Manage orders, delivery companies, and fulfillment from one place."),
                    eyebrow: Language.get("AdminCommandCenter_Launchpad_Eyebrow", alter: "MANAGEMENT"),
                    symbol: "creditcard.fill",
                    themeColor: AdminSurface.primary,
                    state: .normal,
                    isRegular: isTablet
                )

                if isTablet {
                    tabletGridContent
                } else {
                    CommandLaunchpadKPITray(items: items, onRoute: onRoute)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("admin.command.paymentsDelivery")
        }
    }
}

private struct CommandQuickActionsDeck: View {
    let signals: [AdminCommandOrbitSignal]
    let canOpenServices: Bool
    var isRegular: Bool = false
    var isLandscape: Bool = false
    var containerWidth: CGFloat = 0
    let onRoute: (String) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var allDeckItems: [CommandQuickActionItem] {
        let fulfillmentSignal = signals.first { $0.id.contains("fulfillment") }
        let deliverySignal = signals.first { $0.id.contains("delivery") }
        let serviceSignal = signals.first { $0.id == "services" }
        let userSignal = signals.first { $0.id.contains("user") }

        return [
            // 1. Fulfillment Orders
            CommandQuickActionItem(
                id: "fulfillment",
                tag: "fulfillment",
                title: Language.get("AdminQuickActions_Fulfillment", alter: "التنفيذ"),
                subtitle: Language.get("AdminQuickActions_Fulfillment_Subtitle", alter: "معالجة وتحضير"),
                symbolName: "shippingbox.fill",
                accent: Color(red: 0.96, green: 0.55, blue: 0.12),
                badgeCount: (fulfillmentSignal?.count ?? 0) > 0 ? fulfillmentSignal?.count : nil,
                isLive: fulfillmentSignal?.isLive ?? false
            ),
            // 2. Delivery Fleet
            CommandQuickActionItem(
                id: "delivery",
                tag: "delivery",
                title: Language.get("AdminQuickActions_Delivery", alter: "التوصيل"),
                subtitle: Language.get("AdminQuickActions_Delivery_Subtitle", alter: "إسناد ومتابعة"),
                symbolName: "truck.box.fill",
                accent: Color(red: 0.14, green: 0.54, blue: 0.98),
                badgeCount: (deliverySignal?.count ?? 0) > 0 ? deliverySignal?.count : nil,
                isLive: deliverySignal?.isLive ?? false
            ),
            // 3. Services Management
            CommandQuickActionItem(
                id: "services",
                tag: "services",
                title: Language.get("AdminQuickActions_Services", alter: "إدارة الخدمات"),
                subtitle: Language.get("AdminQuickActions_Services_Subtitle", alter: "الباقات والعروض"),
                symbolName: "cross.case.fill",
                accent: Color(uiColor: .ppQuickActionServices),
                badgeCount: (serviceSignal?.count ?? 0) > 0 ? serviceSignal?.count : nil,
                isLive: serviceSignal?.isLive ?? false
            ),
            // 4. Customers Directory
            CommandQuickActionItem(
                id: "usersList",
                tag: "usersList",
                title: Language.get("AdminQuickActions_Users", alter: "المستخدمون"),
                subtitle: Language.get("AdminQuickActions_Users_Subtitle", alter: "الحسابات والصلاحيات"),
                symbolName: "person.2.fill",
                accent: Color(red: 0.05, green: 0.60, blue: 0.56),
                badgeCount: (userSignal?.count ?? 0) > 0 ? userSignal?.count : nil,
                isLive: userSignal?.isLive ?? false
            ),
            // 5. Security & Audit Trail
            CommandQuickActionItem(
                id: "audit",
                tag: "audit",
                title: Language.get("AdminQuickActions_Audit", alter: "سجل التدقيق"),
                subtitle: Language.get("AdminQuickActions_Audit_Subtitle", alter: "الرقابة وتتبع الأمان"),
                symbolName: "lock.shield.fill",
                accent: Color(red: 0.35, green: 0.40, blue: 0.52),
                badgeCount: nil,
                isLive: false
            )
        ].filter { $0.tag != "services" || canOpenServices }
    }


    var body: some View {
        VStack(alignment: .leading, spacing: AdminSectionSpacing.headerToContent(isRegular: isRegular)) {
            AdminSectionHeader(
                title: Language.get("AdminQuickActions_SectionTitle", alter: "إجراءات سريعة"),
                subtitle: Language.get("AdminQuickActions_SectionDetail", alter: "منصة إطلاق فورية للعمليات الميدانية"),
                eyebrow: Language.get("AdminQuickActions_SectionEyebrow", alter: "العمليات الميدانية"),
                symbol: "bolt.fill",
                themeColor: AdminSurface.primary,
                state: .normal,
                isRegular: isRegular
            ) {
                let activeSignalsCount = signals.reduce(0) { $0 + ($1.count > 0 ? 1 : 0) }
                if activeSignalsCount > 0 {
                    Text(String(format: Language.get("AdminQuickActions_SignalsCount_Format", alter: "%d إشارات نشطة"), activeSignalsCount))
                        .font(AdminType.caption2Bold)
                        .foregroundStyle(AdminSurface.primaryText)
                }
            }

            // One continuous surface, one row grammar, one predictable action spine.
            VStack(spacing: 0) {
                ForEach(Array(allDeckItems.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Rectangle()
                            .fill(AdminSurface.hairline.opacity(0.55))
                            .frame(height: 0.5)
                            .padding(.leading, 66)
                            .accessibilityHidden(true)
                    }
                    CommandQuickActionCard(item: item, containerWidth: containerWidth) {
                        onRoute(item.tag)
                    }
                }
            }
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(AdminSurface.hairline.opacity(0.55), lineWidth: 0.7)
                    .allowsHitTesting(false)
            }
            .accessibilityIdentifier("admin.quickActions.fieldOperations")
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

}

private struct CommandQuickActionCard: View {
    let item: CommandQuickActionItem
    var containerWidth: CGFloat = 390
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var icon: some View {
        CommandQuickActionIcon(item: item, size: 20)
            .frame(width: 42, height: 42)
            .background(item.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .accessibilityHidden(true)
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.title)
                .font(AdminType.calloutBold)
                .foregroundStyle(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(item.subtitle)
                .font(AdminType.caption)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var signal: some View {
        if let count = item.badgeCount, count > 0 {
            Text(count.formatted())
                .font(AdminType.calloutBold)
                .monospacedDigit()
                .foregroundStyle(AdminSurface.primaryText)
                .fixedSize()
        } else if item.isLive {
            HStack(spacing: 5) {
                Circle().fill(item.accent).frame(width: 7, height: 7)
                Text(Language.get("AdminQuickActions_Live", alter: "مباشر"))
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(AdminSurface.secondaryText)
            }
            .fixedSize()
        }
    }

    private var forwardAction: some View {
        Image(systemName: "chevron.forward")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(AdminSurface.secondaryText)
            .frame(width: 24, height: 44)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var rowContent: some View {
        if dynamicTypeSize >= .xxxLarge || containerWidth < 360 {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 11) {
                    icon
                    titles
                }
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    signal
                    forwardAction
                }
            }
        } else {
            HStack(spacing: 11) {
                icon
                titles
                signal
                forwardAction
            }
        }
    }

    private var accessibilityValue: String {
        var parts = [item.subtitle]
        if let count = item.badgeCount, count > 0 {
            parts.append(count.formatted())
        } else if item.isLive {
            parts.append(Language.get("AdminQuickActions_Live", alter: "مباشر"))
        }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            rowContent
                .padding(.horizontal, 14)
                .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 13 : 10)
                .frame(maxWidth: .infinity, minHeight: dynamicTypeSize.isAccessibilitySize ? 76 : 68, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.title))
        .accessibilityValue(Text(accessibilityValue))
        .accessibilityHint(Language.get("AdminCommandCenter_OpenHint", alter: "يفتح القسم"))
        .accessibilityIdentifier("admin.quickActions.\(item.id)")
    }
}

// MARK: - Source and Recovery

private struct CommandRecoveryStrip: View {
    let title: String
    let detail: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .ppWarning))
                    .frame(width: 38, height: 38)
                    .background(Color(uiColor: .ppWarning).opacity(0.15), in: RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(AdminType.headline)
                        .foregroundStyle(AdminSurface.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(AdminType.callout)
                        .foregroundStyle(AdminCommandInk.secondary)
                        .lineLimit(3)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button(action: action) {
                HStack(spacing: 8) {
                    Text(actionTitle)
                        .font(AdminType.calloutBold)
                        .lineLimit(1)
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .bold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
            }
            .buttonStyle(CommandPressStyle())
        }
        .padding(16)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                .strokeBorder(Color(uiColor: .ppWarning).opacity(0.35), lineWidth: 0.75)
        )
        .accessibilityElement(children: .contain)
    }
}

private struct CommandCenterSourcePanel: View {
    let tone: AdminCommandTone
    let title: String
    let detail: String
    let sourceNames: [String]
    let showsProgress: Bool
    let actionTitle: String?
    let action: (() -> Void)?

    var body: some View {
        CommandCenterStatePanel(
            tone: tone,
            title: title,
            detail: detail,
            showsProgress: showsProgress,
            actionTitle: actionTitle,
            action: action
        ) {
            if !sourceNames.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sourceNames, id: \.self) { source in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(tone.accent)
                                .frame(width: 6, height: 6)
                                .accessibilityHidden(true)
                            Text(source)
                                .font(AdminType.callout)
                                .foregroundStyle(AdminSurface.primaryText)
                                .lineLimit(nil)
                                .lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous))
            }
        }
    }
}

private struct CommandCenterStatePanel<Extra: View>: View {
    let tone: AdminCommandTone
    let title: String
    let detail: String
    let showsProgress: Bool
    let actionTitle: String?
    let action: (() -> Void)?
    let extra: Extra

    @Environment(\.colorScheme) private var colorScheme

    init(
        tone: AdminCommandTone,
        title: String,
        detail: String,
        showsProgress: Bool,
        actionTitle: String?,
        action: (() -> Void)?,
        @ViewBuilder extra: () -> Extra
    ) {
        self.tone = tone
        self.title = title
        self.detail = detail
        self.showsProgress = showsProgress
        self.actionTitle = actionTitle
        self.action = action
        self.extra = extra()
    }

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                    .fill(tone.softFill)
                    .frame(width: 64, height: 64)
                    .overlay(
                        RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                            .strokeBorder(tone.accent.opacity(0.30), lineWidth: 1.0)
                    )

                if showsProgress {
                    ProgressView().tint(tone.color)
                } else {
                    Image(systemName: tone.symbol)
                        .font(.system(size: 28, weight: .semibold))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(tone.accent)
                }
            }
            .frame(width: 64, height: 64)
            .shadow(color: tone.accent.opacity(0.25), radius: 8, x: 0, y: 3)
            .accessibilityHidden(true)

            VStack(spacing: 8) {
                Text(title)
                    .font(AdminType.title3)
                    .foregroundStyle(AdminSurface.primaryText)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                Text(detail)
                    .font(AdminType.callout)
                    .foregroundStyle(AdminCommandInk.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(nil)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            extra

            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(AdminType.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(
                            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                                .fill(tone.actionFill)
                                .shadow(color: tone.accent.opacity(0.35), radius: 8, x: 0, y: 3)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: CommandCorner.tile, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.25), lineWidth: 0.75)
                        )
                }
                .buttonStyle(CommandPressStyle())
                .accessibilityHint(Language.get("AdminCommandOrbit_Refresh_Hint", alter: nil))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 28)
        .background(
            RoundedRectangle(cornerRadius: CommandCorner.container, style: .continuous)
                .fill(AdminSurface.control)
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.04), radius: 10, x: 0, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CommandCorner.container, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.60 : 0.35), lineWidth: 0.75)
        )
        .accessibilityElement(children: action == nil ? .combine : .contain)
    }
}

private extension CommandCenterStatePanel where Extra == EmptyView {
    init(
        tone: AdminCommandTone,
        title: String,
        detail: String,
        showsProgress: Bool,
        actionTitle: String?,
        action: (() -> Void)?
    ) {
        self.init(
            tone: tone,
            title: title,
            detail: detail,
            showsProgress: showsProgress,
            actionTitle: actionTitle,
            action: action
        ) {
            EmptyView()
        }
    }
}

// MARK: - Category-Defining Section Header Architecture & Spacing Tokens

enum AdminSectionSpacing {
    /// Vertical space between distinct functional sections on the home command center
    /// Enhanced vertical spacing for category-defining architectural separation
    static func interSection(isRegular: Bool) -> CGFloat {
        isRegular ? 44 : 34
    }

    /// Inner vertical spacing between the section header and the section's content cards/grid
    static func headerToContent(isRegular: Bool) -> CGFloat {
        isRegular ? 14 : 11
    }

    /// Vertical space between header/navbar bottom and the first section (POS) header top
    static func navBarToFirstSection(isRegular: Bool) -> CGFloat {
        isRegular ? 32 : 26
    }
}

enum AdminSectionHeaderState: Equatable {
    case normal
    case loading
    case empty(String)
    case error(String)
}

struct AdminSectionHeader<Accessory: View>: View {
    let title: String
    let subtitle: String?
    let eyebrow: String?
    let symbol: String?
    let themeColor: Color
    let state: AdminSectionHeaderState
    let isRegular: Bool
    let onTapHeader: (() -> Void)?
    @ViewBuilder let accessory: () -> Accessory

    init(
        title: String,
        subtitle: String? = nil,
        eyebrow: String? = nil,
        symbol: String? = nil,
        themeColor: Color = AdminSurface.primary,
        state: AdminSectionHeaderState = .normal,
        isRegular: Bool = false,
        onTapHeader: (() -> Void)? = nil,
        @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.eyebrow = eyebrow
        self.symbol = symbol
        self.themeColor = themeColor
        self.state = state
        self.isRegular = isRegular
        self.onTapHeader = onTapHeader
        self.accessory = accessory
    }

    var body: some View {
        if isRegular {
            AdminSectionHeader_iPad(
                title: title,
                subtitle: subtitle,
                eyebrow: eyebrow,
                symbol: symbol,
                themeColor: themeColor,
                state: state,
                onTapHeader: onTapHeader,
                accessory: accessory
            )
        } else {
            AdminSectionHeader_iPhone(
                title: title,
                subtitle: subtitle,
                eyebrow: eyebrow,
                symbol: symbol,
                themeColor: themeColor,
                state: state,
                onTapHeader: onTapHeader,
                accessory: accessory
            )
        }
    }
}

// MARK: - iPhone Dedicated Architecture (Mobile Thumb-Zone & High Density)

private struct AdminSectionHeader_iPhone<Accessory: View>: View {
    let title: String
    let subtitle: String?
    let eyebrow: String?
    let symbol: String?
    let themeColor: Color
    let state: AdminSectionHeaderState
    let onTapHeader: (() -> Void)?
    @ViewBuilder let accessory: () -> Accessory

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmerPhase: CGFloat = 0

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Leading Badge / Emblem
            if let symbol = symbol {
                ZStack {
                    RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                        .fill(themeColor.opacity(0.12))
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(themeColor)
                        .flipsForRightToLeftLayoutDirection(true)
                }
                .frame(width: 32, height: 32)
                .overlay(
                    RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                        .strokeBorder(themeColor.opacity(0.18), lineWidth: 0.5)
                )
                .accessibilityHidden(true)
            }

            // Title & Subtitle Stack
            VStack(alignment: .leading, spacing: 2) {
                if let eyebrow = eyebrow, !eyebrow.isEmpty {
                    Text(eyebrow)
                        .font(Font.custom("Beiruti-Bold", size: 10.5))
                        .foregroundStyle(themeColor)
                        .lineLimit(1)
                }

                if case .loading = state {
                    shimmerPlaceholder(width: 140, height: 18)
                    if subtitle != nil {
                        shimmerPlaceholder(width: 200, height: 12)
                            .padding(.top, 2)
                    }
                } else {
                    Text(title)
                        .font(Font.custom("Beiruti-Bold", size: 19))
                        .foregroundStyle(AdminSurface.primaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: false, vertical: true)

                    if let subtitle = subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(Font.custom("Beiruti-Regular", size: 12.5))
                            .foregroundStyle(AdminCommandInk.secondary)
                            .lineLimit(2)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // Error state message inline
                if case .error(let message) = state {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color(uiColor: .ppWarning))
                        Text(message)
                            .font(Font.custom("Beiruti-Bold", size: 11.5))
                            .foregroundStyle(Color(uiColor: .ppWarning))
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Trailing Accessory
            if case .loading = state {
                shimmerPlaceholder(width: 58, height: 26, isCapsule: true)
            } else {
                accessory()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if let onTapHeader = onTapHeader {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onTapHeader()
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            DispatchQueue.main.async {
                withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
                    shimmerPhase = 1.0
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        var text = title
        if let subtitle = subtitle {
            text += ", " + subtitle
        }
        return text
    }

    @ViewBuilder
    private func shimmerPlaceholder(width: CGFloat, height: CGFloat, isCapsule: Bool = false) -> some View {
        ZStack {
            if isCapsule {
                Capsule(style: .continuous)
                    .fill(AdminSurface.control)
            } else {
                RoundedRectangle(cornerRadius: CommandCorner.micro, style: .continuous)
                    .fill(AdminSurface.control)
            }

            if !reduceMotion {
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color.white.opacity(0.0),
                        Color.white.opacity(0.18),
                        Color.white.opacity(0.0)
                    ]),
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .offset(x: (shimmerPhase * 2 - 1) * width)
            }
        }
        .frame(width: width, height: height)
        .clipped()
    }
}

// MARK: - iPad Dedicated Architecture (Panoramic Flight-Deck & Pointer Intelligence)

private struct AdminSectionHeader_iPad<Accessory: View>: View {
    let title: String
    let subtitle: String?
    let eyebrow: String?
    let symbol: String?
    let themeColor: Color
    let state: AdminSectionHeaderState
    let onTapHeader: (() -> Void)?
    @ViewBuilder let accessory: () -> Accessory

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var shimmerPhase: CGFloat = 0

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            // Prominent Section Emblem Container
            if let symbol = symbol {
                ZStack {
                    RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    themeColor.opacity(0.18),
                                    themeColor.opacity(0.08)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: symbol)
                        .font(.system(size: 16.5, weight: .bold))
                        .foregroundStyle(themeColor)
                        .flipsForRightToLeftLayoutDirection(true)
                }
                .frame(width: 42, height: 42)
                .overlay(
                    RoundedRectangle(cornerRadius: CommandCorner.control, style: .continuous)
                        .strokeBorder(themeColor.opacity(0.24), lineWidth: 0.75)
                )
                .shadow(color: themeColor.opacity(isHovered ? 0.28 : 0.10), radius: isHovered ? 6 : 3, x: 0, y: 1)
                .accessibilityHidden(true)
            }

            // Title & Subtitle Stack
            VStack(alignment: .leading, spacing: 3) {
                if let eyebrow = eyebrow, !eyebrow.isEmpty {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(themeColor)
                            .frame(width: 4.5, height: 4.5)
                        Text(eyebrow)
                            .font(Font.custom("Beiruti-Bold", size: 11.5))
                            .foregroundStyle(themeColor)
                            .lineLimit(1)
                    }
                }

                if case .loading = state {
                    shimmerPlaceholder(width: 200, height: 22)
                    if subtitle != nil {
                        shimmerPlaceholder(width: 320, height: 14)
                            .padding(.top, 2)
                    }
                } else {
                    Text(title)
                        .font(Font.custom("Beiruti-Bold", size: 22))
                        .foregroundStyle(AdminSurface.primaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: false, vertical: true)

                    if let subtitle = subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(Font.custom("Beiruti-Regular", size: 14))
                            .foregroundStyle(AdminCommandInk.secondary)
                            .lineLimit(2)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if case .error(let message) = state {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color(uiColor: .ppWarning))
                        Text(message)
                            .font(Font.custom("Beiruti-Bold", size: 12.5))
                            .foregroundStyle(Color(uiColor: .ppWarning))
                    }
                    .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Trailing Accessory Deck with Pointer Hover
            if case .loading = state {
                shimmerPlaceholder(width: 80, height: 32, isCapsule: true)
            } else {
                accessory()
                    .hoverEffect(.highlight)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovered = hovering
        }
        .onAppear {
            guard !reduceMotion else { return }
            DispatchQueue.main.async {
                withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
                    shimmerPhase = 1.0
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        var text = title
        if let subtitle = subtitle {
            text += ", " + subtitle
        }
        return text
    }

    @ViewBuilder
    private func shimmerPlaceholder(width: CGFloat, height: CGFloat, isCapsule: Bool = false) -> some View {
        ZStack {
            if isCapsule {
                Capsule(style: .continuous)
                    .fill(AdminSurface.control)
            } else {
                RoundedRectangle(cornerRadius: CommandCorner.micro, style: .continuous)
                    .fill(AdminSurface.control)
            }

            if !reduceMotion {
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color.white.opacity(0.0),
                        Color.white.opacity(0.18),
                        Color.white.opacity(0.0)
                    ]),
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .offset(x: (shimmerPhase * 2 - 1) * width)
            }
        }
        .frame(width: width, height: height)
        .clipped()
    }
}

// MARK: - Legacy Compatibility Seam

struct SectionHeader: View {
    let title: String
    let detail: String

    var body: some View {
        AdminSectionHeader(
            title: title,
            subtitle: detail,
            themeColor: AdminSurface.primary
        )
    }
}

struct CommandPressStyle: ButtonStyle {
    var scale: CGFloat = 0.985
    var pressedOpacity: CGFloat = 0.92
    func makeBody(configuration: Configuration) -> some View {
        let animatesScale = UIDevice.current.userInterfaceIdiom != .pad
        return configuration.label
            .scaleEffect(configuration.isPressed && animatesScale ? scale : 1.0)
            .opacity(configuration.isPressed ? pressedOpacity : 1.0)
            .contentShape(Rectangle())
            .animation(
                animatesScale ? (configuration.isPressed ? .easeOut(duration: 0.08) : .spring(response: 0.28, dampingFraction: 0.72)) : nil,
                value: configuration.isPressed
            )
    }
}

// MARK: - Category-Defining Flagship Accounting Sovereign Entry Card

@MainActor
private final class CommandAccountingCardViewModel: ObservableObject {
    @Published private(set) var grossRevenue: Double = 0.0
    @Published private(set) var totalExpenses: Double = 0.0
    @Published private(set) var paidOrderCount: Int = 0
    @Published private(set) var expenseCount: Int = 0
    @Published private(set) var isLoading: Bool = true

    private nonisolated(unsafe) var notificationToken: (any NSObjectProtocol)? = nil
    private nonisolated(unsafe) var branchNotificationToken: (any NSObjectProtocol)? = nil

    private let service: PPAccountingService
    private nonisolated(unsafe) var listeners: [any ListenerRegistration] = []

    init(service: PPAccountingService = .shared()) {
        self.service = service
        self.notificationToken = NotificationCenter.default.addObserver(
            forName: Notification.Name("PPAccountingDataDidChangeNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.sync()
            }
        }
        self.branchNotificationToken = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.PPActiveBranchDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.grossRevenue = 0
                self?.totalExpenses = 0
                self?.paidOrderCount = 0
                self?.expenseCount = 0
                self?.subscribe()
            }
        }
        subscribe()
    }

    deinit {
        listeners.forEach { $0.remove() }
        if let token = notificationToken {
            NotificationCenter.default.removeObserver(token)
        }
        if let token = branchNotificationToken {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func subscribe() {
        listeners.forEach { $0.remove() }
        listeners.removeAll()
        isLoading = true

        let filter = "month"
        let wsReg = service.subscribeAccountingWorkspace(withFilter: filter) { [weak self] _ in
            Task { @MainActor in
                self?.sync()
            }
        }
        let orderReg = service.subscribeOrderRevenue(withFilter: filter) { [weak self] in
            Task { @MainActor in
                self?.sync()
            }
        }
        let expenseReg = service.subscribeExpenses(withFilter: filter) { [weak self] in
            Task { @MainActor in
                self?.sync()
            }
        }
        let txnReg = service.subscribeTransactions(withFilter: filter) { [weak self] in
            Task { @MainActor in
                self?.sync()
            }
        }
        listeners = [wsReg, orderReg, expenseReg, txnReg]
        sync()
    }

    private func sync() {
        let workspace = service.currentWorkspace
        let dashboard = workspace?.primaryDashboard

        // Multi-tier revenue derivation
        if let dashboard, dashboard.income > 0 {
            grossRevenue = dashboard.income
            paidOrderCount = workspace?.incomeCount ?? 0
        } else if let docs = workspace?.documents, !docs.isEmpty {
            let docIncome = docs.filter { $0.kind == "income" }.reduce(0.0) { $0 + $1.total }
            let docCount = docs.filter { $0.kind == "income" }.count
            if docIncome > 0 || docCount > 0 {
                grossRevenue = docIncome
                paidOrderCount = docCount
            } else if service.orderRevenue > 0 || service.orderCount > 0 {
                grossRevenue = service.orderRevenue
                paidOrderCount = service.orderCount
            } else if service.liveTransactionRevenue > 0 || service.liveTransactionCount > 0 {
                grossRevenue = service.liveTransactionRevenue
                paidOrderCount = service.liveTransactionCount
            } else {
                grossRevenue = 0
                paidOrderCount = 0
            }
        } else if service.orderRevenue > 0 || service.orderCount > 0 {
            grossRevenue = service.orderRevenue
            paidOrderCount = service.orderCount
        } else if service.liveTransactionRevenue > 0 || service.liveTransactionCount > 0 {
            grossRevenue = service.liveTransactionRevenue
            paidOrderCount = service.liveTransactionCount
        } else {
            grossRevenue = 0
            paidOrderCount = 0
        }

        // Multi-tier expense derivation
        if let dashboard, dashboard.expenses > 0 {
            totalExpenses = dashboard.expenses
            expenseCount = workspace?.expenseCount ?? 0
        } else if let docs = workspace?.documents, !docs.isEmpty {
            let docExpenses = docs.filter { $0.kind == "expense" }.reduce(0.0) { $0 + $1.total }
            let docCount = docs.filter { $0.kind == "expense" }.count
            if docExpenses > 0 || docCount > 0 {
                totalExpenses = docExpenses
                expenseCount = docCount
            } else if service.liveTotalExpenses > 0 || service.liveExpenseCount > 0 {
                totalExpenses = service.liveTotalExpenses
                expenseCount = service.liveExpenseCount
            } else {
                totalExpenses = 0
                expenseCount = 0
            }
        } else if service.liveTotalExpenses > 0 || service.liveExpenseCount > 0 {
            totalExpenses = service.liveTotalExpenses
            expenseCount = service.liveExpenseCount
        } else {
            totalExpenses = 0
            expenseCount = 0
        }

        isLoading = false
    }

    var netProfit: Double {
        grossRevenue - totalExpenses
    }

    var isProfitable: Bool {
        netProfit >= 0
    }

    var profitMarginPercent: Double {
        guard grossRevenue > 0 else { return 0.0 }
        return (netProfit / grossRevenue) * 100.0
    }

    var expenseRatio: Double {
        guard grossRevenue > 0 else { return totalExpenses > 0 ? 1.0 : 0.0 }
        return min(max(totalExpenses / grossRevenue, 0.0), 1.0)
    }
}

private struct CommandAccountingSovereignCard: View {
    let onRoute: () -> Void
    @StateObject private var viewModel = CommandAccountingCardViewModel()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onRoute()
        }) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "calendar")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .accessibilityHidden(true)
                    Text(Language.get("AdminHome_FinanceMonth", alter: "هذا الشهر"))
                        .font(AdminType.calloutBold)
                        .foregroundStyle(AdminSurface.primaryText)
                    Spacer(minLength: 0)
                    Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                        .foregroundStyle(AdminSurface.primary)
                        .accessibilityHidden(true)
                }
                if viewModel.isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .accessibilityLabel(Text(Language.get("Loading", alter: "جارٍ التحميل")))
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Language.get("AdminHome_FinanceNet", alter: "صافي الربح التشغيلي"))
                            .font(AdminType.subheadline)
                            .foregroundStyle(AdminSurface.secondaryText)
                        Text(money(viewModel.netProfit))
                            .font(Font.custom("Beiruti-Bold", size: 38, relativeTo: .largeTitle))
                            .foregroundStyle(AdminSurface.primaryText)
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                        if viewModel.grossRevenue > 0, viewModel.profitMarginPercent.isFinite {
                            Text(Language.get("AdminHome_FinanceMargin", alter: "هامش الربح") + " · " + viewModel.profitMarginPercent.formatted(.number.precision(.fractionLength(1))) + "%")
                                .font(AdminType.footnote)
                                .foregroundStyle(AdminSurface.secondaryText)
                        }
                    }
                    Divider()
                    ledgerRow(
                        title: Language.get("AdminHome_FinanceRevenue", alter: "الإيرادات"),
                        amount: viewModel.grossRevenue,
                        count: viewModel.paidOrderCount,
                        countLabel: Language.get("AdminHome_FinanceIncomeEntries", alter: "عمليات دخل"),
                        symbol: "arrow.down.left",
                        tint: Color(uiColor: .ppSuccess)
                    )
                    Divider()
                    ledgerRow(
                        title: Language.get("AdminHome_FinanceExpenses", alter: "المصروفات"),
                        amount: viewModel.totalExpenses,
                        count: viewModel.expenseCount,
                        countLabel: Language.get("AdminHome_FinanceExpenseEntries", alter: "سندات صرف"),
                        symbol: "arrow.up.right",
                        tint: Color(uiColor: .ppError)
                    )
                    if viewModel.grossRevenue.isFinite, viewModel.grossRevenue > 0,
                       viewModel.totalExpenses.isFinite, viewModel.totalExpenses >= 0 {
                        VStack(alignment: .leading, spacing: 7) {
                            Text(Language.get("AdminHome_FinanceExpenseRatio", alter: "المصروفات من الإيرادات") + " · " + (viewModel.totalExpenses / viewModel.grossRevenue).formatted(.percent.precision(.fractionLength(1))))
                                .font(AdminType.footnote)
                                .foregroundStyle(AdminSurface.secondaryText)
                            ProgressView(value: viewModel.expenseRatio)
                                .tint(AdminSurface.primary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                HStack {
                    Text(Language.get("AdminHome_FinanceOpen", alter: "فتح الخزينة والتقارير"))
                        .font(AdminType.calloutBold)
                    Spacer(minLength: 0)
                    Image(systemName: Language.isRTL() ? "arrow.left" : "arrow.right")
                        .font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(AdminSurface.primary)
                .frame(minHeight: 44)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: CommandCorner.container))
            .overlay(RoundedRectangle(cornerRadius: CommandCorner.container).strokeBorder(AdminSurface.hairline.opacity(0.6), lineWidth: 0.75))
            .contentShape(RoundedRectangle(cornerRadius: CommandCorner.container))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Language.get("AdminCommandCenter_OpenHint", alter: "يفتح القسم"))
    }

    private func ledgerRow(title: String, amount: Double, count: Int, countLabel: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 32, height: 32)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)
                Text(title).font(AdminType.calloutBold).foregroundStyle(AdminSurface.primaryText)
                Spacer(minLength: 0)
                if !dynamicTypeSize.isAccessibilitySize {
                    Text(money(amount)).font(AdminType.calloutBold).foregroundStyle(AdminSurface.primaryText).monospacedDigit()
                }
            }
            if dynamicTypeSize.isAccessibilitySize {
                Text(money(amount)).font(AdminType.headline).foregroundStyle(AdminSurface.primaryText).monospacedDigit()
            }
            Text(count.formatted() + " " + countLabel)
                .font(AdminType.footnote)
                .foregroundStyle(AdminSurface.secondaryText)
        }
    }

    private func money(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        return value.formatted(.number.precision(.fractionLength(0...2))) + " " + Language.get("QAR", alter: "ر.ق")
    }
}

// MARK: - AXIOM OMEGA: Compact Pets Hotel Operations Disclosure

private struct CommandHotelUnifiedCard: View {
    let isRegular: Bool
    let onRoute: () -> Void
    let onOpenReception: () -> Void
    let onOpenArrivals: () -> Void
    let onOpenDepartures: () -> Void

    @ObservedObject private var viewModel = AdminPetsHotelViewModel.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = false

    private var accent: Color {
        Color(red: 0.58, green: 0.35, blue: 0.95)
    }

    private var hotelMetricsAvailable: Bool {
        viewModel.canViewHotel &&
        !viewModel.requiresBranchSelection &&
        !viewModel.isLoading &&
        viewModel.errorMessage == nil &&
        viewModel.commandCenterSnapshot != nil
    }

    private var sectionTitle: String {
        Language.get("AdminHotel_SectionTitle", alter: "فندق ورعاية الحيوانات")
    }

    private var sectionSubtitle: String {
        Language.get(
            "AdminHotel_SectionDetail",
            alter: "الإشغال والنزلاء، الغرف والأجنحة، ومكتب الاستقبال الفندقي اليومي"
        )
    }

    private var sectionEyebrow: String {
        Language.get("AdminHotel_SectionEyebrow", alter: "الضيافة والرعاية الفندقية")
    }

    private func copy(_ ar: String, _ en: String) -> String {
        Language.isRTL() ? ar : en
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader
            overviewAndReception

            if isExpanded {
                expandedDetails
                    .transition(
                        reduceMotion
                            ? .identity
                            : .opacity.combined(with: .move(edge: .top))
                    )
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            AdminSurface.surface,
            in: RoundedRectangle(cornerRadius: CommandCorner.container, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: CommandCorner.container, style: .continuous)
                .strokeBorder(AdminSurface.hairline.opacity(0.38), lineWidth: 0.7)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("admin.hotel.section")
    }

    private var sectionHeader: some View {
        HStack(spacing: 8) {
            Button(action: onRoute) {
                HStack(spacing: 10) {
                    Image(systemName: "bed.double.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 36, height: 36)
                        .background(
                            accent.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(sectionEyebrow)
                            .font(AdminType.captionBold)
                            .foregroundStyle(accent)
                            .lineLimit(1)

                        Text(sectionTitle)
                            .font(AdminType.headline)
                            .foregroundStyle(AdminSurface.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.88)

                        Text(sectionSubtitle)
                            .font(AdminType.caption)
                            .foregroundStyle(AdminSurface.secondaryText)
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                            .fixedSize(horizontal: false, vertical: true)
                            .lineSpacing(2)
                    }

                    Spacer(minLength: 2)

                    Image(systemName: "chevron.forward")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(sectionTitle)
            .accessibilityValue(sectionSubtitle)
            .accessibilityHint(copy("فتح لوحة الفندق والغرف والنزلاء", "Open hotel dashboard, rooms and guests"))
            .accessibilityIdentifier("admin.hotel.openDashboard")

            Button(action: toggleExpansion) {
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 38, height: 38)
                    .background(
                        accent.opacity(0.09),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                copy(
                    isExpanded ? "إخفاء التفاصيل" : "عرض التفاصيل",
                    isExpanded ? "Hide details" : "Show details"
                )
            )
            .accessibilityValue(copy(isExpanded ? "موسّع" : "مطوي", isExpanded ? "Expanded" : "Collapsed"))
            .accessibilityHint(
                copy(
                    "إظهار أو إخفاء تفاصيل إشغال الغرف وحركة اليوم",
                    "Show or hide room occupancy and today's guest flow"
                )
            )
            .accessibilityIdentifier("admin.hotel.expandCollapse")
        }
    }

    @ViewBuilder
    private var overviewAndReception: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                occupancySummary
                receptionButton
                    .frame(maxWidth: .infinity)
            }
        } else {
            HStack(spacing: 9) {
                occupancySummary
                Spacer(minLength: 0)
                receptionButton
            }
        }
    }

    private var occupancySummary: some View {
        HStack(spacing: 8) {
            Image(systemName: "bed.double.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 30, height: 30)
                .background(
                    accent.opacity(0.09),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(copy("إشغال الغرف", "Room occupancy"))
                    .font(AdminType.caption)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .lineLimit(1)

                if hotelMetricsAvailable && viewModel.totalRoomsCount > 0 {
                    HStack(spacing: 6) {
                        Text(viewModel.occupancyPercentageString)
                            .font(AdminType.calloutBold)
                            .monospacedDigit()
                            .foregroundStyle(AdminSurface.primaryText)
                            .lineLimit(1)

                        Text("\(viewModel.occupiedRoomsCount.formatted()) / \(viewModel.totalRoomsCount.formatted())")
                            .font(AdminType.captionBold)
                            .monospacedDigit()
                            .foregroundStyle(AdminSurface.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                } else if viewModel.isLoading {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(accent)
                        Text(copy("جارٍ تحميل بيانات الفندق", "Loading hotel data"))
                            .font(AdminType.captionBold)
                            .foregroundStyle(AdminSurface.primaryText)
                            .lineLimit(1)
                    }
                } else {
                    Text(
                        hotelMetricsAvailable
                            ? copy("لا توجد غرف مسجلة", "No registered rooms")
                            : copy("بيانات الفندق غير مؤكدة", "Hotel data not verified")
                    )
                    .font(AdminType.captionBold)
                    .foregroundStyle(AdminSurface.primaryText)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 0)

            if hotelMetricsAvailable && viewModel.totalRoomsCount > 0 && !typeSize.isAccessibilitySize {
                ProgressView(value: min(max(viewModel.occupancyRate, 0), 1))
                    .tint(accent)
                    .frame(width: 48)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            AdminSurface.control,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("admin.hotel.occupancySummary")
    }

    private var receptionButton: some View {
        Button(action: onOpenReception) {
            HStack(spacing: 7) {
                Image(systemName: "bell.badge.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)

                Text(
                    typeSize.isAccessibilitySize
                        ? copy("مكتب الاستقبال والتسكين", "Reception & Intake")
                        : copy("الاستقبال", "Reception")
                )
                .font(AdminType.captionBold)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            }
            .foregroundStyle(accent)
            .padding(.horizontal, 11)
            .frame(minHeight: 42)
            .background(
                accent.opacity(0.10),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copy("مكتب الاستقبال والتسكين", "Reception and room assignment"))
        .accessibilityHint(copy("فتح إدارة الحجوزات وتوزيع الغرف", "Open reservations and room allocation"))
        .accessibilityIdentifier("admin.hotel.reception")
    }

    private var expandedDetails: some View {
        VStack(alignment: .leading, spacing: 9) {
            LazyVGrid(columns: metricColumns, spacing: 7) {
                statusTile(
                    copy("مشغول", "Occupied"),
                    viewModel.occupiedRoomsCount,
                    symbol: "bed.double.fill",
                    tint: accent,
                    identifier: "occupied"
                )
                statusTile(
                    copy("متاح", "Available"),
                    viewModel.availableRoomsCount,
                    symbol: "checkmark.circle",
                    tint: .teal,
                    identifier: "available"
                )
                statusTile(
                    copy("التنظيف", "Cleaning"),
                    viewModel.cleaningRoomsCount,
                    symbol: "sparkles",
                    tint: .blue,
                    identifier: "cleaning"
                )
                statusTile(
                    copy("صيانة أو محجوب", "Maintenance / blocked"),
                    viewModel.maintenanceRoomsCount,
                    symbol: "wrench.adjustable",
                    tint: .orange,
                    identifier: "maintenance"
                )
                statusTile(
                    copy("النزلاء المقيمون", "In-house guests"),
                    viewModel.inHouseGuestsCount,
                    symbol: "pawprint.fill",
                    tint: accent,
                    identifier: "inHouseGuests"
                )
                statusTile(
                    copy("إجمالي الغرف", "Total rooms"),
                    viewModel.totalRoomsCount,
                    symbol: "square.grid.2x2",
                    tint: AdminSurface.secondaryText,
                    identifier: "totalRooms"
                )
            }

            if hotelMetricsAvailable && viewModel.attentionGuestsCount > 0 {
                Label(
                    copy("عناية خاصة", "Special care") + " · " + metric(viewModel.attentionGuestsCount),
                    systemImage: "cross.case"
                )
                .font(AdminType.captionBold)
                .foregroundStyle(AdminSurface.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    accent.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .accessibilityIdentifier("admin.hotel.specialCare")
            }

            LazyVGrid(columns: actionColumns, spacing: 7) {
                arrivalDeparture(
                    copy("وصول اليوم", "Today's arrivals"),
                    count: viewModel.arrivalsTodayCount,
                    symbol: "arrow.down.to.line",
                    tint: .teal,
                    identifier: "arrivals",
                    action: onOpenArrivals
                )

                arrivalDeparture(
                    copy("مغادرة اليوم", "Today's departures"),
                    count: viewModel.departuresTodayCount,
                    symbol: "arrow.up.to.line",
                    tint: accent,
                    identifier: "departures",
                    action: onOpenDepartures
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("admin.hotel.expandedDetails")
    }

    private var metricColumns: [GridItem] {
        let count = typeSize.isAccessibilitySize ? 1 : (isRegular ? 3 : 2)
        return Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: 7),
            count: count
        )
    }

    private var actionColumns: [GridItem] {
        let count = typeSize.isAccessibilitySize ? 1 : 2
        return Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: 7),
            count: count
        )
    }

    private func metric(_ count: Int) -> String {
        hotelMetricsAvailable ? count.formatted() : "—"
    }

    private func statusTile(
        _ label: String,
        _ count: Int,
        symbol: String,
        tint: Color,
        identifier: String
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(
                    tint.opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(metric(count))
                    .font(AdminType.calloutBold)
                    .monospacedDigit()
                    .foregroundStyle(AdminSurface.primaryText)

                Text(label)
                    .font(AdminType.caption)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .background(
            AdminSurface.control,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("admin.hotel.metric.\(identifier)")
    }

    private func arrivalDeparture(
        _ title: String,
        count: Int,
        symbol: String,
        tint: Color,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(
                        tint.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(metric(count))
                        .font(AdminType.calloutBold)
                        .monospacedDigit()
                        .foregroundStyle(AdminSurface.secondaryText)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.forward")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .background(
                AdminSurface.control,
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("admin.hotel.\(identifier)")
    }

    private func toggleExpansion() {
        guard !reduceMotion else {
            isExpanded.toggle()
            return
        }

        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
            isExpanded.toggle()
        }
    }
}

// MARK: - Command Hotel Deck

private struct CommandHotelDeck: View {
    let isRegular: Bool
    let onRoute: (String) -> Void
    var onOpenReception: (() -> Void)? = nil
    let onOpenArrivals: () -> Void
    let onOpenDepartures: () -> Void

    var body: some View {
        CommandHotelUnifiedCard(
            isRegular: isRegular,
            onRoute: { onRoute("hotel") },
            onOpenReception: onOpenReception ?? {
                AdminPetsHotelViewModel.shared.selectedTab = .reservations
                onRoute("hotel")
            },
            onOpenArrivals: onOpenArrivals,
            onOpenDepartures: onOpenDepartures
        )
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Sovereign Veterinary Care & Clinical Network Horizon Deck (Deck 4C)

private struct CommandVeterinaryDeck: View {
    let isRegular: Bool
    let onRoute: (String) -> Void
    let onFilterClinics: () -> Void
    let onFilterDoctors: () -> Void
    let onQuickAdd: () -> Void

    @ObservedObject private var store = PPVeterinarianManagementStore.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: AdminSectionSpacing.headerToContent(isRegular: isRegular)) {
            AdminSectionHeader(
                title: Language.get("AdminVet_SectionTitle", alter: "الأطباء البيطريون والعيادات"),
                subtitle: Language.get("AdminVet_SectionDetail", alter: "إدارة الشبكة الطبية، الرخص المهنية، الاشتراكات والعيادات المعتمدة"),
                eyebrow: Language.get("AdminVet_SectionEyebrow", alter: "الرعاية والخدمات البيطرية"),
                symbol: "stethoscope",
                themeColor: Color(uiColor: .ppQuickActionServices),
                state: .normal,
                isRegular: isRegular
            )
            VStack(alignment: .leading, spacing: 14) {
                if store.isLoading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 48)
                        .accessibilityLabel(Text(Language.get("Loading", alter: "جارٍ التحميل")))
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Language.get("AdminVet_TotalEntities", alter: "إجمالي الشبكة الطبية"))
                            .font(AdminType.subheadline)
                            .foregroundStyle(AdminSurface.secondaryText)
                        Text(store.totalCount.formatted())
                            .font(Font.custom("Beiruti-Bold", size: 38, relativeTo: .largeTitle))
                            .foregroundStyle(AdminSurface.primaryText)
                            .monospacedDigit()
                        if store.totalCount > 0 {
                            Text(Language.get("AdminHome_VetActiveRatio", alter: "الحسابات النشطة") + " · " + store.activeCount.formatted() + "/" + store.totalCount.formatted())
                                .font(AdminType.footnote)
                                .foregroundStyle(AdminSurface.secondaryText)
                            ProgressView(value: Double(store.activeCount), total: Double(store.totalCount))
                                .tint(Color(uiColor: .ppQuickActionServices))
                                .accessibilityHidden(true)
                        }
                    }
                }
                Divider()
                networkRoute(title: Language.get("AdminVet_QuickAction_Clinics", alter: "المراكز والعيادات"),
                             subtitle: Language.get("AdminVet_QuickAction_Clinics_Sub", alter: "استعراض المنشآت الطبية"),
                             count: store.clinicsCount, symbol: "building.2.fill", action: onFilterClinics)
                Divider()
                networkRoute(title: Language.get("AdminVet_QuickAction_Doctors", alter: "الأطباء المستقلون"),
                             subtitle: Language.get("AdminVet_QuickAction_Doctors_Sub", alter: "الاستشاريون المرخصون"),
                             count: store.doctorsCount, symbol: "stethoscope", action: onFilterDoctors)
                if !store.isLoading {
                    Divider()
                    metricRow(Language.get("AdminVet_Filter_Premium", alter: "باقات مميزة"), value: store.premiumCount.formatted(), symbol: "crown")
                    if store.expiringSoonCount > 0 {
                        metricRow(Language.get("AdminVet_ExpiringSoon", alter: "تجديد مستحق"), value: store.expiringSoonCount.formatted(), symbol: "clock")
                    }
                    if store.averageCost.isFinite, store.averageCost > 0 {
                        metricRow(Language.get("AdminVet_AvgFee", alter: "متوسط الاستشارة"),
                                  value: store.averageCost.formatted(.number.precision(.fractionLength(0...2))) + " " + Language.get("QAR", alter: "ر.ق"), symbol: "banknote")
                    }
                }
                Button {
                    onRoute("vets")
                } label: {
                    HStack {
                        Text(Language.get("AdminVet_Manage_Network", alter: "إدارة الشبكة الطبية"))
                            .font(AdminType.calloutBold)
                        Spacer(minLength: 0)
                        Image(systemName: Language.isRTL() ? "arrow.left" : "arrow.right")
                    }
                    .foregroundStyle(AdminSurface.primary)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                if isRegular {
                    Button(action: onQuickAdd) {
                        Label(Language.get("AdminVet_QuickAdd", alter: "إضافة فورية"), systemImage: "plus")
                            .font(AdminType.calloutBold)
                            .foregroundStyle(AdminSurface.primary)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: CommandCorner.container))
            .overlay(RoundedRectangle(cornerRadius: CommandCorner.container).strokeBorder(AdminSurface.hairline.opacity(0.6), lineWidth: 0.75))
        }
        .onAppear { store.startListening() }
    }

    private func networkRoute(title: String, subtitle: String, count: Int, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        }) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .ppQuickActionServices))
                    .frame(width: 40, height: 40)
                    .background(Color(uiColor: .ppQuickActionServices).opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(AdminType.headline).foregroundStyle(AdminSurface.primaryText)
                    Text(subtitle).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                    if dynamicTypeSize.isAccessibilitySize, !store.isLoading {
                        Text(count.formatted()).font(AdminType.calloutBold).foregroundStyle(AdminSurface.primaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !dynamicTypeSize.isAccessibilitySize, !store.isLoading {
                    Text(count.formatted()).font(AdminType.headline).foregroundStyle(AdminSurface.primaryText).monospacedDigit()
                }
                Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func metricRow(_ title: String, value: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(AdminSurface.secondaryText).accessibilityHidden(true)
            Text(title).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
            Spacer(minLength: 0)
            Text(value).font(AdminType.calloutBold).foregroundStyle(AdminSurface.primaryText).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}
