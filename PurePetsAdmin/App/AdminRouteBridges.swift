//
//  AdminRouteBridges.swift
//  PurePetsAdmin
//

import SwiftUI
import FirebaseAuth

extension UIViewController {
    @discardableResult
    fileprivate func pp_embedSwiftUI<V: View>(_ swiftUIView: V, respectsSafeArea: Bool = false) -> UIHostingController<some View> {
        extendedLayoutIncludesOpaqueBars = true
        edgesForExtendedLayout = .all
        let host = UIHostingController(rootView: swiftUIView.ignoresSafeArea(edges: respectsSafeArea ? [] : .all))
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
        return host
    }
}

@objc public class AdminPaymentListHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        let session = AdminSession(source: PPAdminSessionSnapshot())
        pp_embedSwiftUI(AdminPaymentListView(session: session) { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }
    public override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); navigationController?.setNavigationBarHidden(true, animated: animated) }
}

@objc public final class AdminPaymentSettingsHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        let session = AdminSession(source: PPAdminSessionSnapshot())
        pp_embedSwiftUI(AdminPaymentSettingsView(session: session) { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }
    public override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); navigationController?.setNavigationBarHidden(true, animated: animated) }
}

@objc public final class AdminPaymentDetailHostingController: UIViewController {
    private let orderID: String
    @objc public init(orderID: String) { self.orderID = orderID; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        let session = AdminSession(source: PPAdminSessionSnapshot())
        pp_embedSwiftUI(AdminPaymentDetailView(orderID: orderID, session: session) { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        }, respectsSafeArea: true)
    }
}

@objc public final class AdminFulfillmentListHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        let session = AdminSession(source: PPAdminSessionSnapshot())
        pp_embedSwiftUI(AdminFulfillmentListView(session: session) { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }
    public override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); navigationController?.setNavigationBarHidden(true, animated: animated) }
}

@objc public final class AdminFulfillmentOverrideHostingController: UIViewController {
    private let record: PPFulfillmentRecord
    private let fulfillmentActions = FulfillmentListViewModel()
    @objc public init(record: PPFulfillmentRecord) {
        self.record = record
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        let snap = FulfillmentRecordSnapshot(record: record)
        pp_embedSwiftUI(FulfillmentOverrideView(
            record: snap,
            isPushMode: true,
            onDismiss: { [weak self] in
                guard let self = self else {
                    PPAdminNavigationFallback.popOrDismiss()
                    return
                }
                PPAdminNavigationFallback.popOrDismiss(from: self)
            },
            onCommit: { [weak self] expectedStatus, target, reason, note, notify, completion in
                guard let self else { completion(.failed); return }
                self.fulfillmentActions.executeAdminOverride(
                    record: snap, expectedStatus: expectedStatus, targetStatus: target,
                    reason: reason, note: note, notify: notify, completion: completion
                )
            }
        ))
    }

    private var priorNavigationBarHidden: Bool?

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        priorNavigationBarHidden = navigationController?.isNavigationBarHidden
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let prior = priorNavigationBarHidden {
            navigationController?.setNavigationBarHidden(prior, animated: animated)
        }
    }
}

@objc public final class AdminDeliveryListHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        pp_embedSwiftUI(AdminDeliveryListView { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        }, respectsSafeArea: true)
    }
    public override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); navigationController?.setNavigationBarHidden(true, animated: animated) }
}

@objc public final class AdminPOSFastSellHostingController: UIViewController {
    private let sessionActivityIndicator = UIActivityIndicatorView(style: .large)
    private var sessionRestoreGeneration = UUID()
    private var hasInstalledPOSHost = false

    public override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        hidesBottomBarWhenPushed = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        hidesBottomBarWhenPushed = true
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        extendedLayoutIncludesOpaqueBars = true
        edgesForExtendedLayout = .all
        showSessionRestoreLoadingState()
        restoreCanonicalSession()
    }

    private func showSessionRestoreLoadingState() {
        sessionActivityIndicator.translatesAutoresizingMaskIntoConstraints = false
        sessionActivityIndicator.color = .ppPrimary
        sessionActivityIndicator.startAnimating()
        view.addSubview(sessionActivityIndicator)
        NSLayoutConstraint.activate([
            sessionActivityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            sessionActivityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func restoreCanonicalSession() {
        let generation = UUID()
        sessionRestoreGeneration = generation

        PPAdminSessionBridge.restoreCurrentSession { [weak self] snapshot, error in
            DispatchQueue.main.async {
                guard let self, self.sessionRestoreGeneration == generation, !self.hasInstalledPOSHost else { return }
                guard let snapshot, !snapshot.uid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    self.presentSessionRestoreFailure(error)
                    return
                }
                self.installPOSHost(session: AdminSession(source: snapshot))
            }
        }
    }

    private func installPOSHost(session: AdminSession) {
        guard !hasInstalledPOSHost else { return }
        hasInstalledPOSHost = true
        sessionActivityIndicator.stopAnimating()
        sessionActivityIndicator.removeFromSuperview()

        pp_embedSwiftUI(AdminPOSFastSellView(session: session) { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }

    private func presentSessionRestoreFailure(_ error: Error?) {
        sessionActivityIndicator.stopAnimating()
        let message = error?.localizedDescription ?? Language.get("StatusUserDocError", alter: nil)
        let alert = UIAlertController(
            title: Language.get("Error", alter: nil),
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: Language.get("OK", alter: nil), style: .default) { [weak self] _ in
            guard let self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
        present(alert, animated: true)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.pp_enableSwipeToPop()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        navigationController?.pp_enableSwipeToPop()
    }
}

@objc public final class AdminPOSHistoryHostingController: UIViewController {
    public override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        hidesBottomBarWhenPushed = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        hidesBottomBarWhenPushed = true
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppSurface

        let session = AdminSession(source: PPAdminSessionSnapshot())
        let swiftUIView = AdminPOSHistoryView(session: session, onDismiss: { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        }, onStartFastSell: { [weak self] in
            guard let self = self, let nav = self.navigationController else { return }
            let fastSellVC = AdminPOSFastSellHostingController()
            fastSellVC.hidesBottomBarWhenPushed = true
            nav.pushViewController(fastSellVC, animated: true)
        })

        extendedLayoutIncludesOpaqueBars = true
        edgesForExtendedLayout = .all
        let host = UIHostingController(rootView: swiftUIView)
        host.view.backgroundColor = .clear
        host.extendedLayoutIncludesOpaqueBars = true
        host.edgesForExtendedLayout = .all
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.pp_enableSwipeToPop()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        navigationController?.pp_enableSwipeToPop()
    }
}

@objc public final class AdminProformaInvoicesHostingController: UIViewController {
    private let sessionActivityIndicator = UIActivityIndicatorView(style: .large)
    private var sessionRestoreGeneration = UUID()
    private var isRestoringSession = false
    private var hasInstalledProformaHost = false

    public override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        modalPresentationStyle = .fullScreen
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        modalPresentationStyle = .fullScreen
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        modalPresentationStyle = .fullScreen
        view.backgroundColor = .ppBackground
        hidesBottomBarWhenPushed = true
        sessionActivityIndicator.translatesAutoresizingMaskIntoConstraints = false
        sessionActivityIndicator.color = .ppPrimary
        sessionActivityIndicator.accessibilityLabel = Language.get("Loading", alter: nil)
        view.addSubview(sessionActivityIndicator)
        NSLayoutConstraint.activate([
            sessionActivityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            sessionActivityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        restoreCanonicalSession()
    }

    private func restoreCanonicalSession() {
        guard !isRestoringSession, !hasInstalledProformaHost else { return }
        isRestoringSession = true
        sessionActivityIndicator.startAnimating()
        let generation = UUID()
        sessionRestoreGeneration = generation

        // The route factory has no session argument. Restore canonical staff authority
        // before mounting the permission-gated document workspace.
        PPAdminSessionBridge.restoreCurrentSession { [weak self] snapshot, error in
            DispatchQueue.main.async {
                guard let self, self.sessionRestoreGeneration == generation,
                      !self.hasInstalledProformaHost else { return }
                self.isRestoringSession = false
                guard error == nil, let snapshot, !snapshot.uid.isEmpty,
                      snapshot.uid == Auth.auth().currentUser?.uid else {
                    self.presentSessionRestoreFailure(error)
                    return
                }
                self.installProformaHost(session: AdminSession(source: snapshot))
            }
        }
    }

    private func installProformaHost(session: AdminSession) {
        guard !hasInstalledProformaHost else { return }
        hasInstalledProformaHost = true
        sessionActivityIndicator.stopAnimating()
        sessionActivityIndicator.removeFromSuperview()
        pp_embedSwiftUI(AdminProformaInvoicesView(session: session, onDismiss: { [weak self] in
            PPAdminNavigationFallback.popOrDismiss(from: self)
        }), respectsSafeArea: true)
    }

    private func presentSessionRestoreFailure(_ error: Error?) {
        sessionActivityIndicator.stopAnimating()
        let alert = UIAlertController(
            title: Language.get("Proforma_Error_Title", alter: nil),
            message: error?.localizedDescription ?? Language.get("Proforma_Error_Unauthenticated", alter: nil),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: Language.get("Proforma_Retry", alter: nil), style: .default) { [weak self] _ in
            self?.restoreCanonicalSession()
        })
        alert.addAction(UIAlertAction(title: Language.get("Proforma_Back", alter: nil), style: .cancel) { [weak self] _ in
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
        present(alert, animated: true)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.pp_enableSwipeToPop()
    }

}

@objc public final class AdminBranchesHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        pp_embedSwiftUI(AdminBranchesView { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@objc public final class AdminHomeControlHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        pp_embedSwiftUI(AdminHomeControlView { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@objc public final class AdminStaffManagementHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        pp_embedSwiftUI(AdminStaffManagementView { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@objc public final class AdminAccountingHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        let session = AdminSession(source: PPAdminSessionSnapshot())
        pp_embedSwiftUI(AdminAccountingView(session: session) { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@objc public final class AdminCategoriesHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        pp_embedSwiftUI(AdminCategoriesView { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@objc public final class AdminPetsHotelHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        view.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage()
        pp_embedSwiftUI(AdminPetsHotelHubView { [weak self] in
            guard let self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        view.semanticContentAttribute = Language.semanticAttributeForCurrentLanguage()
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@objc public final class AdminRoleRankSecurityLevelsHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        let rootView = NavigationView {
            AdminRoleRankSecurityLevelsView { [weak self] in
                guard let self = self else {
                    PPAdminNavigationFallback.popOrDismiss()
                    return
                }
                PPAdminNavigationFallback.popOrDismiss(from: self)
            }
        }
        .navigationViewStyle(.stack)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)

        pp_embedSwiftUI(rootView)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@objc @MainActor public final class AdminRoleRankHostingBridge: NSObject {
    @objc(makeViewController)
    public static func makeViewController() -> UIViewController {
        return makeViewController(onDismiss: nil)
    }

    @objc(makeViewControllerWithOnDismiss:)
    public static func makeViewController(onDismiss: (() -> Void)? = nil) -> UIViewController {
        let rootView = NavigationView {
            AdminRoleRankSecurityLevelsView(onDismiss: onDismiss)
        }
        .navigationViewStyle(.stack)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        let host = UIHostingController(rootView: rootView.ignoresSafeArea())
        host.view.backgroundColor = .clear
        host.extendedLayoutIncludesOpaqueBars = true
        host.edgesForExtendedLayout = .all
        return host
    }
}

@objc public final class AdminModerationHostingController: UIViewController {
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        pp_embedSwiftUI(AdminModerationView { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            if let nav = self.navigationController, nav.viewControllers.count > 1 {
                nav.popViewController(animated: true)
            } else if let presenting = self.presentingViewController {
                presenting.dismiss(animated: true)
            } else if let parentNav = self.parent?.navigationController, parentNav.viewControllers.count > 1 {
                parentNav.popViewController(animated: true)
            } else if let parentPresenting = self.parent?.presentingViewController {
                parentPresenting.dismiss(animated: true)
            } else {
                PPAdminNavigationFallback.popOrDismiss(from: self)
            }
        }, respectsSafeArea: true)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }
}

@objc @MainActor public final class AdminModerationHostingBridge: NSObject {
    @objc(makeViewController)
    public static func makeViewController() -> UIViewController {
        return makeViewController(onDismiss: nil)
    }

    @objc(makeViewControllerWithOnDismiss:)
    public static func makeViewController(onDismiss: (() -> Void)? = nil) -> UIViewController {
        let host = UIHostingController(rootView: AdminModerationView {
            if let onDismiss = onDismiss {
                onDismiss()
            } else {
                PPAdminNavigationFallback.popOrDismiss()
            }
        })
        host.view.backgroundColor = .ppBackground
        host.extendedLayoutIncludesOpaqueBars = true
        host.edgesForExtendedLayout = .all
        return host
    }
}

@objc public final class AdminNotificationComposerHostingController: UIViewController {
    private var priorNavigationBarHidden: Bool?

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        pp_embedSwiftUI(AdminNotificationComposerView { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        priorNavigationBarHidden = navigationController?.isNavigationBarHidden
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let prior = priorNavigationBarHidden {
            navigationController?.setNavigationBarHidden(prior, animated: animated)
        }
    }
}

@objc public final class AdminNotificationSettingsHostingController: UIViewController {
    private var priorNavigationBarHidden: Bool?

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        pp_embedSwiftUI(AdminNotificationSettingsView { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        })
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        priorNavigationBarHidden = navigationController?.isNavigationBarHidden
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let prior = priorNavigationBarHidden {
            navigationController?.setNavigationBarHidden(prior, animated: animated)
        }
    }
}

@objc public final class AdminServicesHostingController: UIViewController {
    private var priorNavigationBarHidden: Bool?

    private func openRequests(canManage: Bool) {
        // The legacy services list embeds this host as a child of the stack's top controller.
        guard let navigation = navigationController, let top = navigation.topViewController,
              top === self || top === parent, navigation.transitionCoordinator == nil else { return }
        let requests = AdminServiceRequestsHostingController(canManage: canManage)
        requests.hidesBottomBarWhenPushed = true
        navigation.pushViewController(requests, animated: true)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        pp_embedSwiftUI(AdminServicesView(onDismiss: { [weak self] in
            guard let self = self else {
                PPAdminNavigationFallback.popOrDismiss()
                return
            }
            PPAdminNavigationFallback.popOrDismiss(from: self)
        }, onOpenRequests: { [weak self] canManage in
            self?.openRequests(canManage: canManage)
        }, onOpenService: { [weak self] service in
            guard let self else { return }
            let detail = PPServiceDetailViewController(service: service)
            detail.hidesBottomBarWhenPushed = true
            if let navigation = self.navigationController {
                guard navigation.topViewController === self else { return }
                navigation.pushViewController(detail, animated: true)
            } else {
                let navigation = UINavigationController(rootViewController: detail)
                navigation.modalPresentationStyle = .fullScreen
                self.present(navigation, animated: true)
            }
        }, onAddService: { [weak self] in
            guard let self else { return }
            let controller = PPAddEditServiceViewController(service: nil)
            controller.hidesBottomBarWhenPushed = true
            if let navigation = self.navigationController {
                navigation.pushViewController(controller, animated: true)
            } else {
                PPAdminNavigationFallback.presentOrPush(controller, from: self)
            }
        }, onEditService: { [weak self] service in
            guard let self else { return }
            let controller = PPAddEditServiceViewController(service: service)
            controller.hidesBottomBarWhenPushed = true
            if let navigation = self.navigationController {
                navigation.pushViewController(controller, animated: true)
            } else {
                PPAdminNavigationFallback.presentOrPush(controller, from: self)
            }
        }, onModerateService: { [weak self] service in
            guard let self else { return }
            let controller = PPServiceModerationViewController(service: service)
            controller.hidesBottomBarWhenPushed = true
            if let navigation = self.navigationController {
                navigation.pushViewController(controller, animated: true)
            } else {
                PPAdminNavigationFallback.presentOrPush(controller, from: self)
            }
        }))
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        priorNavigationBarHidden = navigationController?.isNavigationBarHidden
        navigationController?.setNavigationBarHidden(true, animated: animated)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let prior = priorNavigationBarHidden {
            navigationController?.setNavigationBarHidden(prior, animated: animated)
        }
    }
}

private final class AdminServiceRequestsHostingController: UIViewController {
    private let canManage: Bool
    private var priorNavigationBarHidden: Bool?

    init(canManage: Bool) {
        self.canManage = canManage
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .ppBackground
        let requests = PPAdminServiceRequestsView(canManage: canManage) { [weak self] in
            // The workflow dismissal helper would also close the underlying Services screen.
            guard let self, let navigation = self.navigationController,
                  navigation.topViewController === self, navigation.transitionCoordinator == nil else { return }
            navigation.popViewController(animated: true)
        }
        pp_embedSwiftUI(requests, respectsSafeArea: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        priorNavigationBarHidden = navigationController?.isNavigationBarHidden
        navigationController?.setNavigationBarHidden(true, animated: animated)
        navigationController?.pp_enableSwipeToPop()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let prior = priorNavigationBarHidden {
            navigationController?.setNavigationBarHidden(prior, animated: animated)
        }
    }
}
