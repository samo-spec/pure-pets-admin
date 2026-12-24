import UIKit

// MARK: - Design Metrics (Mirrors Users iOS PPAlert)

private enum PPAlertSpace {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let base: CGFloat = 16
    static let lg: CGFloat = 20
    static let xxl: CGFloat = 32
}

private enum PPAlertCorner {
    static let medium: CGFloat = 18
    static let card: CGFloat = 22
    static let large: CGFloat = 42
}

// MARK: - Objective-C Bridge Entry Point

// PPAlertHelper remains the Objective-C API and action owner. This presenter
// mirrors the consumer iOS PPAlert window-hosted UIKit architecture.
@MainActor
@objc(PPAlertSwiftUIPresenter)
final class PPAlertSwiftUIPresenter: NSObject {
    @objc(showIn:type:title:subtitle:icon:actionTitles:actionStyles:defaultActionIndex:placeholder:initialText:secureEntry:keyboardType:isVerificationCode:isSheet:allowsCancellation:autoFocusTextField:canCoalesce:presentationFailed:selection:)
    static func show(
        in source: UIViewController?,
        type: Int,
        title: String,
        subtitle: String,
        icon: UIImage?,
        actionTitles: [String],
        actionStyles: [NSNumber],
        defaultActionIndex: Int,
        placeholder: String?,
        initialText: String?,
        secureEntry: Bool,
        keyboardType: Int,
        isVerificationCode: Bool,
        isSheet: Bool,
        allowsCancellation: Bool,
        autoFocusTextField: Bool,
        canCoalesce: Bool,
        presentationFailed: (() -> Void)?,
        selection: @escaping (Int, String) -> Void
    ) {
        let alertType = PPAlertType(rawValue: type) ?? .info
        let choices: [PPAlertChoice] = actionTitles.enumerated().map { index, label in
            let rawStyle = index < actionStyles.count ? actionStyles[index].intValue : PPAlertActionStyle.secondary.rawValue
            let style = PPAlertActionStyle(rawValue: rawStyle) ?? .secondary
            return PPAlertChoice(title: label, style: style) { text in
                selection(index, text)
            }
        }
        let input: PPAlertInput? = alertType == .textInput
            ? PPAlertInput(
                placeholder: placeholder,
                initialText: initialText,
                secure: secureEntry,
                keyboard: UIKeyboardType(rawValue: keyboardType) ?? .default,
                verification: isVerificationCode
            )
            : nil

        let request = PPAlertRequest(
            type: alertType,
            title: title,
            subtitle: subtitle,
            icon: icon,
            choices: choices,
            explicitDefaultIndex: defaultActionIndex,
            input: input,
            isSheet: isSheet,
            allowsDismissal: allowsCancellation,
            canCoalesce: canCoalesce,
            presentationFailed: presentationFailed
        )
        let alert = PPAlertWindowView(request: request)
        if autoFocusTextField {
            alert.autoFocusTextField = true
        }
        alert.show(in: source)
    }
}

// MARK: - Request Models

private struct PPAlertChoice {
    let title: String
    var style: PPAlertActionStyle
    let perform: ((String) -> Void)?
}

private struct PPAlertInput {
    var placeholder: String?
    var initialText: String?
    var secure = false
    var keyboard: UIKeyboardType = .default
    var verification = false
}

private struct PPAlertRequest {
    let type: PPAlertType
    let title: String
    let subtitle: String
    let icon: UIImage?
    let choices: [PPAlertChoice]
    let input: PPAlertInput?
    let isSheet: Bool
    let cancelIndex: Int?
    let defaultIndex: Int?
    let canCoalesce: Bool
    let presentationFailed: (() -> Void)?

    private static var okTitle: String {
        let localized = Language.get("OK", alter: nil)
        return localized.isEmpty ? NSLocalizedString("OK", comment: "") : localized
    }

    init(
        type: PPAlertType,
        title: String,
        subtitle: String?,
        icon: UIImage? = nil,
        choices: [PPAlertChoice],
        explicitDefaultIndex: Int = NSNotFound,
        input: PPAlertInput? = nil,
        isSheet: Bool = false,
        allowsDismissal: Bool = false,
        canCoalesce: Bool = false,
        presentationFailed: (() -> Void)? = nil
    ) {
        self.type = type
        self.title = title
        self.subtitle = subtitle ?? ""
        self.icon = icon
        self.input = input
        self.isSheet = isSheet
        self.presentationFailed = presentationFailed

        let items = choices.isEmpty
            ? [PPAlertChoice(title: Self.okTitle, style: .cancel, perform: nil)]
            : choices
        self.choices = items
        self.cancelIndex = allowsDismissal ? items.firstIndex { $0.style == .cancel } : nil

        if explicitDefaultIndex >= 0 && explicitDefaultIndex < items.count && items[explicitDefaultIndex].style != .cancel {
            self.defaultIndex = explicitDefaultIndex
        } else {
            let primary = items.indices.filter { items[$0].style == .primary }
            self.defaultIndex = primary.count == 1 ? primary.first : nil
        }

        self.canCoalesce = canCoalesce && !isSheet && type != .confirmation && input == nil && items.count == 1
    }
}

// MARK: - Window-Hosted Presentation (Matches Users iOS PPAlert.swift)

@MainActor
private final class PPAlertWindowView: UIView {
    private enum Phase { case idle, waiting, entering, ready, leaving, finished }

    fileprivate let request: PPAlertRequest
    private let surface: PPAlertSurface
    private let backdrop = UIControl()
    private let blur = UIVisualEffectView(effect: nil)
    private var phase: Phase = .idle
    private weak var queue: PPAlertQueue?
    private var transition: UIViewPropertyAnimator?
    private var acceptedAction: (() -> Void)?

    var autoFocusTextField: Bool

    init(request: PPAlertRequest) {
        self.request = request
        self.surface = PPAlertSurface(request: request)
        self.autoFocusTextField = request.input?.verification == true
        super.init(frame: .zero)
        semanticContentAttribute = Language.semanticAttributeForCurrentLanguage()
        accessibilityViewIsModal = true
        accessibilityIdentifier = "pp.alert"
        translatesAutoresizingMaskIntoConstraints = false

        blur.isUserInteractionEnabled = false
        backdrop.isAccessibilityElement = false
        backdrop.addTarget(self, action: #selector(cancel), for: .touchUpInside)
        for view in [blur, backdrop, surface] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        // A single resizing viewport also follows undocked keyboards on iPad.
        keyboardLayoutGuide.followsUndockedKeyboard = true
        let restingBottom = surface.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor)
        restingBottom.priority = .defaultHigh
        let keyboard = surface.bottomAnchor.constraint(lessThanOrEqualTo: keyboardLayoutGuide.topAnchor)
        keyboard.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            surface.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: PPAlertSpace.sm),
            surface.bottomAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.bottomAnchor),
            surface.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
            surface.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            restingBottom,
            keyboard
        ])

        surface.onChoice = { [weak self] index in self?.activate(index, tapped: true) }
        surface.onDefault = { [weak self] in self?.confirm() }
        surface.onCancel = { [weak self] in self?.cancel() }
        surface.onPull = { [weak self] progress in self?.backdrop.alpha = 1 - progress * 0.4 }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(in vc: UIViewController?) {
        guard phase == .idle else { return }
        guard let host = Self.hostWindow(for: vc) else {
            lostHost()
            return
        }
        phase = .waiting
        let lane = PPAlertQueue.forWindow(host)
        queue = lane
        lane.enqueue(self, fallbackFocus: vc?.viewIfLoaded)
    }

    private static func hostWindow(for presenter: UIViewController?) -> UIWindow? {
        for owner in [presenter, presenter?.navigationController, presenter?.presentingViewController] {
            if let window = owner?.viewIfLoaded?.window {
                // Never move a prompt across scenes once its presenter has a window.
                guard !window.isHidden, window.windowScene?.activationState != .unattached else { return nil }
                return window
            }
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.filter { $0.activationState == .foregroundActive }
        let candidates = active.isEmpty ? scenes.filter { $0.activationState == .foregroundInactive } : active
        let windows = candidates.flatMap(\.windows).filter { !$0.isHidden && $0.alpha > 0 && $0.windowLevel == .normal }
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    fileprivate func duplicates(_ other: PPAlertWindowView) -> Bool {
        phase != .leaving && request.canCoalesce && other.request.canCoalesce &&
            request.type == other.request.type && request.title == other.request.title &&
            request.subtitle == other.request.subtitle &&
            request.choices.first?.title == other.request.choices.first?.title &&
            request.icon === other.request.icon
    }

    fileprivate func attach(to host: UIWindow) {
        guard phase == .waiting else { return }
        phase = .entering
        host.addSubview(self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: host.leadingAnchor),
            trailingAnchor.constraint(equalTo: host.trailingAnchor),
            topAnchor.constraint(equalTo: host.topAnchor),
            bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        host.layoutIfNeeded()
        becomeFirstResponder()

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(settle), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(settle), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(updateBackdrop), name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)

        surface.prepareEntrance()
        backdrop.backgroundColor = .clear
        let animator: UIViewPropertyAnimator
        if UIAccessibility.isReduceMotionEnabled {
            animator = UIViewPropertyAnimator(duration: 0.16, curve: .easeOut, animations: nil)
        } else {
            animator = UIViewPropertyAnimator(duration: 0.30, dampingRatio: 0.91, animations: nil)
        }
        animator.addAnimations { [weak self] in
            self?.updateBackdrop()
            self?.surface.appear()
        }
        animator.addCompletion { [weak self] _ in self?.didEnter() }
        transition = animator
        animator.startAnimation()

        let feedback = UINotificationFeedbackGenerator()
        switch request.type {
        case .error: feedback.notificationOccurred(.error)
        case .warning: feedback.notificationOccurred(.warning)
        case .success: feedback.notificationOccurred(.success)
        default:
            if request.choices.contains(where: { $0.style == .destructive }) {
                feedback.notificationOccurred(.warning)
            }
        }
    }

    @objc private func updateBackdrop() {
        guard phase == .entering || phase == .ready else { return }
        let solid = UIAccessibility.isReduceTransparencyEnabled
        blur.effect = solid ? nil : UIBlurEffect(style: .systemUltraThinMaterialDark)
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(solid ? 0.64 : 0.22)
    }

    private func didEnter() {
        guard phase == .entering, window != nil else { return }
        transition = nil
        phase = .ready
        surface.ready = true
        if autoFocusTextField && surface.focusField() { return }
        UIAccessibility.post(notification: .screenChanged, argument: surface.initialFocus)
    }

    @objc private func settle() {
        surface.resetMotion()
        guard let transition, transition.state == .active else { return }
        transition.stopAnimation(false)
        transition.finishAnimation(at: .end)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let hit = super.hitTest(point, with: event) else { return nil }
        return phase == .ready ? hit : self
    }

    override var canBecomeFirstResponder: Bool { true }

    override var keyCommands: [UIKeyCommand]? {
        var commands = [UIKeyCommand]()
        if request.defaultIndex != nil {
            commands.append(UIKeyCommand(input: "\r", modifierFlags: [], action: #selector(confirm)))
        }
        if request.cancelIndex != nil {
            commands.append(UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(cancel)))
        }
        return commands
    }

    @objc private func confirm() {
        guard phase == .ready, !surface.composing else { return }
        guard let index = request.defaultIndex else {
            endEditing(true)
            becomeFirstResponder()
            return
        }
        activate(index)
    }

    @objc private func cancel() {
        guard let index = request.cancelIndex else { return }
        activate(index)
    }

    override func accessibilityPerformEscape() -> Bool {
        guard phase == .ready, request.cancelIndex != nil else { return false }
        cancel()
        return true
    }

    private func activate(_ index: Int, tapped: Bool = false) {
        guard phase == .ready, surface.canActivate(index) else { return }
        phase = .leaving
        surface.beginDismissal()
        if let perform = request.choices[index].perform {
            let value = surface.text
            acceptedAction = { perform(value) }
        }
        if tapped { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        endEditing(true)
        resignFirstResponder()
        guard phase == .leaving else { return }
        let animator = UIViewPropertyAnimator(
            duration: UIAccessibility.isReduceMotionEnabled ? 0.14 : 0.20,
            curve: .easeInOut,
            animations: nil
        )
        animator.addAnimations { [weak self] in
            self?.blur.effect = nil
            self?.backdrop.backgroundColor = .clear
            self?.surface.disappear()
        }
        animator.addCompletion { [weak self] _ in self?.finish() }
        transition = animator
        animator.startAnimation()
    }

    fileprivate func lostHost() {
        guard phase != .finished else { return }
        if phase != .leaving { acceptedAction = request.presentationFailed }
        if transition?.state == .active { transition?.stopAnimation(true) }
        finish()
    }

    private func finish() {
        guard phase != .finished else { return }
        phase = .finished
        transition = nil
        NotificationCenter.default.removeObserver(self)
        removeFromSuperview()
        let callback = acceptedAction
        acceptedAction = nil
        // Keep the queue occupied until reentrant callbacks have returned.
        callback?()
        queue?.finished(self)
    }
}

// MARK: - One Active Alert Per Window

@MainActor
private final class PPAlertQueue: NSObject {
    private static let lanes = NSMapTable<UIWindow, PPAlertQueue>.weakToStrongObjects()
    private weak var host: UIWindow?
    private weak var restoreFocus: AnyObject?
    private var active: PPAlertWindowView?
    private var waiting = [PPAlertWindowView]()

    static func forWindow(_ window: UIWindow) -> PPAlertQueue {
        if let lane = lanes.object(forKey: window) { return lane }
        let lane = PPAlertQueue()
        lane.host = window
        lanes.setObject(lane, forKey: window)
        if let scene = window.windowScene {
            NotificationCenter.default.addObserver(
                lane,
                selector: #selector(disconnected),
                name: UIScene.didDisconnectNotification,
                object: scene
            )
        }
        return lane
    }

    func enqueue(_ alert: PPAlertWindowView, fallbackFocus: UIView?) {
        guard let host else { alert.lostHost(); return }
        if let active {
            guard !active.duplicates(alert), !waiting.contains(where: { $0.duplicates(alert) }) else { return }
            waiting.append(alert)
            return
        }
        restoreFocus = (UIAccessibility.focusedElement(using: nil) as AnyObject?) ?? fallbackFocus
        active = alert
        alert.attach(to: host)
    }

    func finished(_ alert: PPAlertWindowView) {
        guard active === alert else { return }
        active = nil
        guard let host, host.windowScene?.activationState != .unattached else {
            disconnected()
            return
        }
        if !waiting.isEmpty {
            let next = waiting.removeFirst()
            active = next
            next.attach(to: host)
        } else {
            let target = restoreFocus
            restoreFocus = nil
            if let view = target as? UIView, view.window !== host {
                UIAccessibility.post(notification: .screenChanged, argument: nil)
            } else {
                UIAccessibility.post(notification: .screenChanged, argument: target)
            }
        }
    }

    @objc private func disconnected() {
        let pending = [active].compactMap { $0 } + waiting
        waiting.removeAll()
        active = nil
        restoreFocus = nil
        let window = host
        host = nil
        NotificationCenter.default.removeObserver(self)
        for alert in pending { alert.lostHost() }
        if let window { Self.lanes.removeObject(forKey: window) }
    }
}

// MARK: - Surface Layout (Matches Users iOS PPAlertSurface.swift)

@MainActor
private final class PPAlertSurface: UIView, UIGestureRecognizerDelegate {
    private let request: PPAlertRequest
    private let stage = UIView()
    private let paper = UIView()
    private let wash = CAGradientLayer()
    private let scroll = UIScrollView()
    private let title = UILabel()
    private let message = UILabel()
    private let actions = UIView()
    private let separator = UIView()
    private let companion: PPAlertCompanion
    private let input: PPAlertField?
    private var buttons = [PPAlertButton]()
    private var lastViewport = CGSize.zero
    private var pan: UIPanGestureRecognizer?
    private var bottomAligned = false
    private var canDrag = false
    private var isDragging = false
    private var dismissing = false
    var onChoice: ((Int) -> Void)?
    var onDefault: (() -> Void)?
    var onCancel: (() -> Void)?
    var onPull: ((CGFloat) -> Void)?
    var ready = false

    init(request: PPAlertRequest) {
        self.request = request
        self.companion = PPAlertCompanion(request: request)
        self.input = request.input.map { PPAlertField(input: $0, title: request.title) }
        super.init(frame: .zero)
        semanticContentAttribute = Language.semanticAttributeForCurrentLanguage()
        addSubview(stage)
        stage.addSubview(paper)
        stage.addSubview(companion)
        paper.backgroundColor = .ppElevatedSurface
        paper.layer.cornerCurve = .continuous
        paper.clipsToBounds = true
        paper.layer.addSublayer(wash)
        paper.addSubview(scroll)
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.keyboardDismissMode = .interactive
        scroll.alwaysBounceVertical = false
        scroll.scrollsToTop = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.addSubview(title)
        scroll.addSubview(message)
        title.text = request.title
        title.accessibilityIdentifier = "pp.alert.title"
        title.accessibilityTraits.insert(.header)
        title.textColor = .ppTextPrimary
        message.text = request.subtitle
        message.accessibilityIdentifier = "pp.alert.message"
        for label in [title, message] {
            label.numberOfLines = 0
            label.textAlignment = .center
            label.isHidden = label.text?.isEmpty != false
            label.lineBreakMode = .byWordWrapping
            label.semanticContentAttribute = semanticContentAttribute
        }

        paper.addSubview(actions)
        separator.backgroundColor = .ppSeparator
        separator.isAccessibilityElement = false
        actions.addSubview(separator)
        for (index, item) in request.choices.enumerated() {
            let button = PPAlertButton(
                item: item,
                index: index,
                useSurface: request.isSheet || request.defaultIndex == nil
            )
            button.onContact = { [weak self] touched in
                guard let self, self.ready else { return }
                self.companion.look(towards: touched.map {
                    ($0.center.x / max(1, self.actions.bounds.width) - 0.5) * 2
                })
            }
            button.addTarget(self, action: #selector(selected(_:)), for: .touchUpInside)
            actions.addSubview(button)
            buttons.append(button)
        }

        if let input {
            scroll.addSubview(input)
            input.onFocus = { [weak self] in self?.revealField() }
            input.onReturn = { [weak self] in self?.onDefault?() }
            if input.verification, let index = request.defaultIndex {
                buttons[index].isEnabled = false
                input.onProgress = { [weak self] count, complete in
                    guard let self else { return }
                    self.companion.followCode(position: count, count: PPAlertField.codeLength)
                    let button = self.buttons[index]
                    guard button.isEnabled != complete else { return }
                    if UIAccessibility.isReduceMotionEnabled {
                        button.isEnabled = complete
                    } else {
                        UIView.transition(
                            with: button,
                            duration: 0.16,
                            options: [.transitionCrossDissolve, .allowUserInteraction, .beginFromCurrentState],
                            animations: { button.isEnabled = complete }
                        )
                    }
                }
            }
        }

        if request.isSheet && request.cancelIndex != nil {
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
            recognizer.delegate = self
            stage.addGestureRecognizer(recognizer)
            pan = recognizer
        }
        restyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func restyle() {
        title.font = PPAlertStyle.font(28, .title1, bold: true, traits: traitCollection)
        message.font = PPAlertStyle.font(18, .body, traits: traitCollection)
        let highContrast = traitCollection.accessibilityContrast == .high
        message.textColor = highContrast ? .ppTextPrimary : .ppTextSecondary
        buttons.forEach { $0.applyType() }
        input?.applyType()
        let accent = UIColor.ppAccentText.resolvedColor(with: traitCollection)
        wash.colors = [
            accent.withAlphaComponent(highContrast ? 0 : 0.07).cgColor,
            accent.withAlphaComponent(0).cgColor
        ]
        setNeedsLayout()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        restyle()
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        stage.frame.contains(point)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !dismissing, bounds.width > 0, bounds.height > 0 else { return }
        let isPhone = traitCollection.userInterfaceIdiom == .phone
        let dock = isPhone && traitCollection.horizontalSizeClass != .regular && bounds.width < 560
        let width = dock ? bounds.width : min(440, max(1, bounds.width - PPAlertSpace.xxl))
        let padding = width < 350 ? PPAlertSpace.base : PPAlertSpace.lg
        let inner = max(1, width - padding * 2)
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        let actionHeight = arrangeButtons(width: inner, large: large)
        var copyHeight: CGFloat = 0
        for label in [title, message] where !label.isHidden {
            if copyHeight > 0 { copyHeight += PPAlertSpace.sm }
            let size = label.sizeThatFits(CGSize(width: inner, height: .greatestFiniteMagnitude))
            label.frame = CGRect(x: padding, y: copyHeight, width: inner, height: ceil(size.height))
            copyHeight = label.frame.maxY
        }
        let previousInputFrame = input?.frame
        if let input {
            if copyHeight > 0 { copyHeight += PPAlertSpace.lg }
            let height = input.sizeThatFits(CGSize(width: inner, height: 0)).height
            input.frame = CGRect(x: padding, y: copyHeight, width: inner, height: height)
            copyHeight = input.frame.maxY
        }

        // The keyboard guide rests at the safe bottom when the keyboard is hidden.
        let safeBottom = superview?.safeAreaInsets.bottom ?? 0
        let gap = (superview?.bounds.maxY ?? frame.maxY) - frame.maxY
        let extensionHeight: CGFloat = dock && gap <= safeBottom + 1 ? max(0, gap) : 0
        let bottom = dock ? PPAlertSpace.md : PPAlertSpace.base
        let spacing = copyHeight > 0 ? PPAlertSpace.lg : 0
        let content = copyHeight + spacing + actionHeight
        // Shrink the artwork first so a number pad can arrive without replacing
        // the companion on a nearly full screen. Text and hit targets keep their size.
        let artSpace = bounds.height - content - bottom - 46
        let compact = large || artSpace < 60
        let artScale: CGFloat = compact ? 1 : min(1, artSpace / 90)
        let crown: CGFloat = compact ? 20 : 90 * artScale
        let top: CGFloat = compact ? 34 : 46
        let visible = max(1, bounds.height - crown - top - bottom)
        let used = min(content, visible)
        let height = crown + top + used + bottom + extensionHeight
        let originY = dock ? bounds.height + extensionHeight - height : (bounds.height - height) * 0.5
        bottomAligned = dock
        canDrag = dock && request.isSheet && request.cancelIndex != nil
        if isDragging && lastViewport != bounds.size { endDrag(animated: false) }
        lastViewport = bounds.size

        // Set bounds and center, never a transformed frame during a spring or an interactive pull.
        stage.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        stage.center = CGPoint(x: bounds.midX, y: originY + height * 0.5)
        paper.frame = CGRect(x: 0, y: crown, width: width, height: height - crown)
        paper.layer.maskedCorners = dock
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        paper.layer.cornerRadius = compact ? PPAlertCorner.card : PPAlertCorner.large
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wash.frame = CGRect(x: 0, y: 0, width: width, height: min(130, paper.bounds.height))
        CATransaction.commit()
        companion.setCompact(compact)
        companion.transform = CGAffineTransform(scaleX: artScale, y: artScale)
        companion.center = CGPoint(x: width / 2, y: crown - 30 * artScale)

        // On very short viewports one continuous scroll is safer than two competing scroll areas.
        let fixed = content <= visible || visible - actionHeight - spacing >= max(108, (input?.bounds.height ?? 0) + 24)
        let owner: UIView = fixed ? paper : scroll
        if actions.superview !== owner { owner.addSubview(actions) }
        let viewport = fixed ? max(0, used - actionHeight - spacing) : used
        let previous = scroll.bounds.size
        scroll.frame = CGRect(x: 0, y: top, width: width, height: viewport)
        scroll.contentSize = CGSize(width: width, height: fixed ? copyHeight : content)
        scroll.isScrollEnabled = scroll.contentSize.height > viewport
        actions.frame = CGRect(
            x: padding,
            y: fixed ? top + viewport + spacing : copyHeight + spacing,
            width: inner,
            height: actionHeight
        )
        if input?.field.isFirstResponder == true,
           previous != scroll.bounds.size || previousInputFrame != input?.frame {
            revealField()
        }
    }

    private func arrangeButtons(width: CGFloat, large: Bool) -> CGFloat {
        let normal = buttons.filter { $0.actionStyle != .cancel }
        let cancels = buttons.filter { $0.actionStyle == .cancel }
        var ordered = normal + cancels
        let half = (width - PPAlertSpace.sm) / 2
        let threeChoices = !request.isSheet && normal.count == 2 && normal.first?.actionStyle == .primary && cancels.count == 1
        // Keep the safe alternative beside or immediately after the primary choice,
        // including when the label lengths force all actions onto their own rows.
        if threeChoices && normal[1].actionStyle == .destructive { ordered.swapAt(1, 2) }
        let pair = threeChoices && !large && ordered.dropFirst().allSatisfy { $0.fits(onOneLine: half) }

        var y: CGFloat = 0
        func place(_ button: PPAlertButton, x: CGFloat, width: CGFloat, height: CGFloat) {
            button.bounds = CGRect(x: 0, y: 0, width: width, height: height)
            button.center = CGPoint(x: x + width / 2, y: y + height / 2)
        }
        separator.isHidden = !pair
        for (index, button) in ordered.enumerated() {
            if index > 0 { y += PPAlertSpace.sm }
            if pair && index == 1 {
                let trailing = ordered[2]
                let height = max(
                    button.sizeThatFits(CGSize(width: half, height: 0)).height,
                    trailing.sizeThatFits(CGSize(width: half, height: 0)).height
                )
                let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
                place(button, x: rtl ? width - half : 0, width: half, height: height)
                place(trailing, x: rtl ? 0 : width - half, width: half, height: height)
                separator.frame = CGRect(x: width / 2, y: y + (height - 24) / 2, width: 1, height: 24)
                y += height
                break
            }
            let height = button.sizeThatFits(CGSize(width: width, height: 0)).height
            place(button, x: 0, width: width, height: height)
            y += height
        }
        actions.accessibilityElements = ordered
        return y
    }

    private func revealField() {
        guard let input, scroll.bounds.height > 0 else { return }
        scroll.scrollRectToVisible(input.frame.insetBy(dx: 0, dy: -PPAlertSpace.sm), animated: false)
    }

    var initialFocus: UIView? {
        if !title.isHidden { return title }
        if !message.isHidden { return message }
        if let input { return input.field }
        return buttons.first
    }

    var text: String { input?.value ?? "" }
    var composing: Bool { input?.field.markedTextRange != nil }

    func canActivate(_ index: Int) -> Bool {
        guard buttons.indices.contains(index), buttons[index].isEnabled else { return false }
        return buttons[index].actionStyle == .cancel || (input?.isReady ?? true)
    }

    func focusField() -> Bool { input?.field.becomeFirstResponder() ?? false }

    @objc private func selected(_ sender: PPAlertButton) {
        guard ready, !isDragging else { return }
        onChoice?(sender.tag)
    }

    func prepareEntrance() {
        stage.alpha = 0
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        stage.transform = bottomAligned
            ? CGAffineTransform(translationX: 0, y: stage.bounds.height + PPAlertSpace.base)
            : CGAffineTransform(translationX: 0, y: PPAlertSpace.lg).scaledBy(x: 0.94, y: 0.94)
        companion.arrive()
    }

    func appear() {
        stage.transform = .identity
        stage.alpha = 1
    }

    func beginDismissal() {
        ready = false
        dismissing = true
    }

    func disappear() {
        stage.alpha = 0
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let offset = bottomAligned ? stage.bounds.height + PPAlertSpace.base : PPAlertSpace.md
        stage.transform = CGAffineTransform(translationX: 0, y: offset)
    }

    func resetMotion() {
        companion.resetMotion()
        input?.resetMotion()
        if isDragging { endDrag(animated: false) }
        for button in buttons {
            button.layer.removeAllAnimations()
            button.transform = .identity
        }
    }

    @objc private func drag(_ recognizer: UIPanGestureRecognizer) {
        guard ready, canDrag else { return }
        let dy = max(0, recognizer.translation(in: self).y)
        switch recognizer.state {
        case .began:
            isDragging = true
        case .changed:
            guard isDragging else { return }
            if !UIAccessibility.isReduceMotionEnabled {
                stage.transform = CGAffineTransform(translationX: 0, y: dy)
            }
            onPull?(min(1, dy / 220))
        case .ended:
            guard isDragging else { return }
            if dy > 88 || (dy > 12 && recognizer.velocity(in: self).y > 720) {
                isDragging = false
                onCancel?()
            } else {
                endDrag(animated: true)
            }
        case .cancelled, .failed:
            endDrag(animated: true)
        default: break
        }
    }

    private func endDrag(animated: Bool) {
        isDragging = false
        let restore: () -> Void = {
            self.stage.transform = CGAffineTransform.identity
            self.onPull?(0)
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.26,
                delay: 0,
                usingSpringWithDamping: 0.88,
                initialSpringVelocity: 0,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: restore
            )
        } else {
            restore()
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan, gestureRecognizer === pan else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        let velocity = pan.velocity(in: self)
        return ready && canDrag && velocity.y > abs(velocity.x) && scroll.contentOffset.y <= 0
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // A drag starting on a choice must never be interpreted as an outside cancel.
        guard let view = touch.view, !view.isDescendant(of: actions) else { return false }
        return !view.isDescendant(of: scroll) || !scroll.isScrollEnabled
    }
}

// MARK: - Companion Mascot (Matches Users iOS PPAlertCompanion.swift)

@MainActor
private final class PPAlertCompanion: UIView {
    private let head = UIImageView()
    private let gaze = UIView()
    private let eyes = UIImageView()
    private let paws = UIImageView()
    private let tagBackground = UIView()
    private let symbol = UIImageView()
    private let quiet: Bool
    private var idleGaze: CGFloat = 0
    private var isCompact = false

    init(request: PPAlertRequest) {
        let hasRisk = request.choices.contains { $0.style == .destructive }
        let destructiveOnly = hasRisk && request.defaultIndex == nil
        quiet = request.type == .error || request.type == .warning || destructiveOnly
        super.init(frame: CGRect(x: 0, y: 0, width: 180, height: 120))
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        head.image = quiet ? Artwork.concerned : Artwork.neutral
        eyes.image = request.type == .success ? Artwork.happy : Artwork.open
        paws.image = Artwork.paws
        addSubview(head)
        head.addSubview(gaze)
        gaze.addSubview(eyes)
        addSubview(paws)
        addSubview(tagBackground)
        tagBackground.addSubview(symbol)

        let iconName: String
        let ink: UIColor
        switch request.type {
        case .success:
            iconName = "checkmark"
            ink = .ppSuccess
        case .warning:
            iconName = "exclamationmark"
            ink = .ppWarning
        case .error:
            iconName = "xmark"
            ink = .ppError
        case .info:
            iconName = "info"
            ink = .ppPrimary
        case .confirmation:
            iconName = destructiveOnly ? "exclamationmark" : "questionmark"
            ink = destructiveOnly ? .ppError : .ppPrimary
        case .textInput:
            iconName = destructiveOnly ? "exclamationmark" : "pencil"
            ink = destructiveOnly ? .ppError : .ppPrimary
        @unknown default:
            iconName = "info"
            ink = .ppPrimary
        }

        tagBackground.backgroundColor = .ppElevatedSurface
        tagBackground.layer.cornerRadius = 21
        tagBackground.layer.shadowColor = UIColor.black.cgColor
        tagBackground.layer.shadowRadius = 5
        tagBackground.layer.shadowOffset = CGSize(width: 0, height: 2)
        tagBackground.layer.shadowOpacity = 0.14
        let configuration = UIImage.SymbolConfiguration(pointSize: 19, weight: .bold)
        symbol.image = request.icon ?? UIImage(systemName: iconName, withConfiguration: configuration)
        symbol.preferredSymbolConfiguration = configuration
        symbol.contentMode = .scaleAspectFit
        symbol.tintColor = .white
        let disc = UIView(frame: CGRect(x: 3, y: 3, width: 36, height: 36))
        disc.layer.cornerRadius = 18
        disc.backgroundColor = quiet || request.type == .success ? Self.deepInk(ink) : .ppPrimary
        tagBackground.insertSubview(disc, belowSubview: symbol)
        symbol.frame = CGRect(x: 10, y: 10, width: 22, height: 22)
        head.frame = bounds
        gaze.frame = CGRect(x: 48, y: 43, width: 84, height: 24)
        eyes.frame = gaze.bounds
        paws.frame = bounds
        tagBackground.frame = CGRect(x: 69, y: 81, width: 42, height: 42)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = CGSize(width: 0, height: 4)
        layer.shadowOpacity = 0.10
        layer.shadowRadius = 4
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // PP semantic colors are intended for marks. Deepen them behind the white symbol.
    private static func deepInk(_ color: UIColor) -> UIColor {
        UIColor { traits in
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard color.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
            else { return .ppPressedAction }
            return UIColor(red: r * 0.55, green: g * 0.55, blue: b * 0.55, alpha: 1)
        }
    }

    func setCompact(_ compact: Bool) {
        guard compact != isCompact else { return }
        isCompact = compact
        head.isHidden = compact
        paws.isHidden = compact
        if compact { resetMotion() }
    }

    func arrive() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        tagBackground.transform = CGAffineTransform(scaleX: 0.80, y: 0.80)
        UIView.animate(
            withDuration: 0.26,
            delay: 0.04,
            usingSpringWithDamping: 0.78,
            initialSpringVelocity: 0,
            options: [.beginFromCurrentState, .allowUserInteraction]
        ) {
            self.tagBackground.transform = .identity
        }
        guard !isCompact, !quiet else { return }
        head.transform = CGAffineTransform(translationX: 0, y: 14).scaledBy(x: 0.94, y: 0.94)
        UIView.animate(
            withDuration: 0.30,
            delay: 0,
            usingSpringWithDamping: 0.78,
            initialSpringVelocity: 0,
            options: [.allowUserInteraction, .beginFromCurrentState]
        ) {
            self.head.transform = .identity
        }
        let blink = CAKeyframeAnimation(keyPath: "transform.scale.y")
        blink.values = [1, 0.08, 1]
        blink.duration = 0.18
        blink.beginTime = eyes.layer.convertTime(CACurrentMediaTime(), from: nil) + 0.40
        eyes.layer.add(blink, forKey: "arrivalBlink")
    }

    func followCode(position: Int, count: Int) {
        idleGaze = position == count ? 0 : (CGFloat(position) - CGFloat(count - 1) / 2) * 1.25
        look(towards: nil)
    }

    /// The offset is measured from the rendered button, so mirrored actions stay in sync.
    func look(towards offset: CGFloat?) {
        guard !isCompact, !UIAccessibility.isReduceMotionEnabled else { return }
        let shift = offset.map { min(1, max(-1, $0)) }
        let angle = quiet ? 0 : (shift ?? 0) * 0.09
        let transform = CGAffineTransform(translationX: 0, y: shift == nil ? 0 : 2).rotated(by: angle)
        UIView.animate(
            withDuration: 0.18,
            delay: 0,
            options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut]
        ) {
            self.head.transform = transform
            self.gaze.transform = CGAffineTransform(
                translationX: shift.map { $0 * 3.5 } ?? self.idleGaze,
                y: shift == nil ? 0 : 2
            )
        }
    }

    func resetMotion() {
        for view in [head, gaze, eyes, tagBackground] {
            view.layer.removeAllAnimations()
            view.transform = .identity
        }
    }
}

@MainActor
private enum Artwork {
    static let cream = UIColor(red: 1, green: 0.956, blue: 0.898, alpha: 1)
    static let cocoa = UIColor(red: 0.32, green: 0.23, blue: 0.255, alpha: 1)
    static let apricot = UIColor(red: 0.925, green: 0.60, blue: 0.35, alpha: 1)
    static let coral = UIColor(red: 0.93, green: 0.60, blue: 0.54, alpha: 1)
    static let pupil = UIColor(red: 0.157, green: 0.114, blue: 0.14, alpha: 1)
    static let neutral = face(concerned: false)
    static let concerned = face(concerned: true)
    static let open = eyes(happy: false)
    static let happy = eyes(happy: true)

    private static func stroke(
        _ context: CGContext,
        _ color: UIColor,
        _ width: CGFloat,
        _ start: CGPoint,
        _ end: CGPoint,
        via control: CGPoint? = nil
    ) {
        context.setStrokeColor(color.cgColor)
        context.setLineCap(.round)
        context.setLineWidth(width)
        context.move(to: start)
        if let control { context.addQuadCurve(to: end, control: control) }
        else { context.addLine(to: end) }
        context.strokePath()
    }

    private static func face(concerned: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 180, height: 120)).image { renderer in
            let c = renderer.cgContext
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
            c.setFillColor(cream.cgColor)
            c.move(to: p(33, 44))
            c.addQuadCurve(to: p(36, 3), control: p(23, 1))
            c.addQuadCurve(to: p(67, 19), control: p(46, 2))
            c.addQuadCurve(to: p(113, 19), control: p(90, 11))
            c.addQuadCurve(to: p(145, 3), control: p(136, 1))
            c.addQuadCurve(to: p(147, 44), control: p(157, 4))
            c.addCurve(to: p(90, 100), control1: p(171, 92), control2: p(119, 100))
            c.addCurve(to: p(33, 44), control1: p(61, 100), control2: p(9, 92))
            c.fillPath()
            c.setFillColor(cocoa.cgColor)
            c.move(to: p(33, 44))
            c.addQuadCurve(to: p(36, 3), control: p(23, 1))
            c.addQuadCurve(to: p(67, 19), control: p(46, 2))
            c.addQuadCurve(to: p(88, 15), control: p(76, 16))
            c.addQuadCurve(to: p(78, 46), control: p(83, 25))
            c.addQuadCurve(to: p(47, 65), control: p(73, 65))
            c.addQuadCurve(to: p(27, 59), control: p(35, 64))
            c.fillPath()
            c.setFillColor(apricot.cgColor)
            c.move(to: p(95, 15))
            c.addQuadCurve(to: p(113, 19), control: p(104, 16))
            c.addQuadCurve(to: p(145, 3), control: p(136, 1))
            c.addQuadCurve(to: p(147, 44), control: p(157, 4))
            c.addQuadCurve(to: p(152, 61), control: p(152, 54))
            c.addQuadCurve(to: p(114, 61), control: p(131, 72))
            c.addQuadCurve(to: p(101, 34), control: p(103, 54))
            c.fillPath()
            for mirror in [false, true] {
                c.saveGState()
                if mirror {
                    c.translateBy(x: 180, y: 0)
                    c.scaleBy(x: -1, y: 1)
                }
                c.setFillColor(coral.cgColor)
                c.move(to: p(40, 35))
                c.addQuadCurve(to: p(41, 13), control: p(31, 5))
                c.addLine(to: p(56, 24))
                c.fillPath()
                if concerned {
                    stroke(c, cream, 3, p(56, 42), p(67, 37), via: p(62, 42))
                } else {
                    stroke(c, cream, 3, p(54, 41), p(63, 38), via: p(58, 37))
                }
                stroke(c, coral.withAlphaComponent(0.66), 5, p(46, 69), p(55, 69))
                stroke(c, cream, 2, p(37, 66), p(14, 62))
                stroke(c, cream, 2, p(40, 73), p(18, 78))
                c.restoreGState()
            }
            stroke(c, cocoa, 2.3, p(90, 65), p(90, 69))
            stroke(c, cocoa, 2.3, p(80, 70), p(90, 69), via: p(85, concerned ? 70 : 76))
            stroke(c, cocoa, 2.3, p(90, 69), p(100, 70), via: p(95, concerned ? 70 : 76))
            c.setFillColor(UIColor(red: 0.62, green: 0.30, blue: 0.31, alpha: 1).cgColor)
            c.move(to: p(85, 62))
            c.addCurve(to: p(95, 62), control1: p(85, 59), control2: p(95, 59))
            c.addQuadCurve(to: p(85, 62), control: p(90, 71))
            c.fillPath()
            c.setFillColor(UIColor.ppPrimary.cgColor)
            c.move(to: p(67, 83))
            c.addQuadCurve(to: p(113, 83), control: p(90, 90))
            c.addLine(to: p(110, 93))
            c.addLine(to: p(70, 93))
            c.fillPath()
        }
    }

    private static func eyes(happy: Bool) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 84, height: 24)).image { renderer in
            let c = renderer.cgContext
            for x: CGFloat in [14, 70] {
                if happy {
                    stroke(c, pupil, 4, CGPoint(x: x - 7, y: 13), CGPoint(x: x + 7, y: 13), via: CGPoint(x: x, y: 2))
                } else {
                    c.setFillColor(pupil.cgColor)
                    c.fillEllipse(in: CGRect(x: x - 7.4, y: 3.4, width: 14.8, height: 17.2))
                    c.setFillColor(UIColor.white.cgColor)
                    c.fillEllipse(in: CGRect(x: x - 4.3, y: 6.7, width: 4.6, height: 4.6))
                }
            }
        }
    }

    static let paws = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 120)).image { renderer in
        let c = renderer.cgContext
        for center: CGFloat in [40, 140] {
            c.setFillColor(cream.cgColor)
            c.fillEllipse(in: CGRect(x: center - 17, y: 79, width: 34, height: 26))
            for x in [center - 5, center + 5] {
                stroke(c, coral.withAlphaComponent(0.65), 2, CGPoint(x: x, y: 103), CGPoint(x: x, y: 97))
            }
        }
    }
}

// MARK: - Controls (Matches Users iOS PPAlertControls.swift)

@MainActor
private enum PPAlertStyle {
    static func font(
        _ size: CGFloat,
        _ style: UIFont.TextStyle,
        bold: Bool = false,
        traits: UITraitCollection
    ) -> UIFont {
        let family = bold ? "Beiruti-Bold" : "Beiruti-Regular"
        let base = UIFont(name: family, size: size) ?? .systemFont(ofSize: size, weight: bold ? .bold : .regular)
        return UIFontMetrics(forTextStyle: style).scaledFont(for: base, compatibleWith: traits)
    }

    static let riskInk = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.58, blue: 0.54, alpha: 1)
            : UIColor(red: 0.66, green: 0.14, blue: 0.13, alpha: 1)
    }
}

@MainActor
private final class PPAlertButton: UIButton {
    let actionStyle: PPAlertActionStyle
    var onContact: ((PPAlertButton?) -> Void)?
    private let caption = UILabel()
    private let warning = UIImageView(image: UIImage(systemName: "exclamationmark.triangle"))
    private let surface: UIColor

    init(item: PPAlertChoice, index: Int, useSurface: Bool) {
        actionStyle = item.style
        switch item.style {
        case .primary: surface = .ppPrimary
        case .destructive: surface = useSurface ? UIColor.ppError.withAlphaComponent(0.09) : .clear
        case .secondary: surface = useSurface ? .ppSecondarySurface : .clear
        case .cancel: surface = .clear
        @unknown default: surface = .clear
        }
        super.init(frame: .zero)
        tag = index
        semanticContentAttribute = Language.semanticAttributeForCurrentLanguage()
        isPointerInteractionEnabled = true
        isAccessibilityElement = true
        accessibilityLabel = item.title
        accessibilityIdentifier = "pp.alert.action.\(index)"
        layer.cornerCurve = .continuous
        caption.text = item.title
        caption.numberOfLines = 0
        caption.isAccessibilityElement = false
        caption.textAlignment = .center
        caption.lineBreakMode = .byWordWrapping
        addSubview(caption)
        if actionStyle == .destructive {
            warning.contentMode = .scaleAspectFit
            warning.tintColor = PPAlertStyle.riskInk
            warning.isAccessibilityElement = false
            addSubview(warning)
        }
        applyType()
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func applyType() {
        caption.font = PPAlertStyle.font(actionStyle == .primary ? 20 : 18, .headline, bold: true, traits: traitCollection)
    }

    private var symbolSpace: CGFloat { actionStyle == .destructive ? 20 + PPAlertSpace.sm : 0 }

    func fits(onOneLine width: CGFloat) -> Bool {
        guard let text = caption.text, let font = caption.font, !text.contains("\n") else { return false }
        let measured = (text as NSString).size(withAttributes: [.font: font])
        return ceil(measured.width) + 2 * PPAlertSpace.md + symbolSpace <= width
    }

    private func textSize(_ width: CGFloat) -> CGSize {
        let available = max(1, width - 2 * PPAlertSpace.md - symbolSpace)
        let measured = caption.sizeThatFits(CGSize(width: available, height: .greatestFiniteMagnitude))
        return CGSize(width: min(available, ceil(measured.width)), height: ceil(measured.height))
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let minimum: CGFloat = actionStyle == .primary ? 56 : 52
        return CGSize(width: size.width, height: max(minimum, textSize(size.width).height + 2 * PPAlertSpace.md))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(28, bounds.height / 2)
        let size = textSize(bounds.width)
        let x = (bounds.width - size.width - symbolSpace) / 2
        let rtl = effectiveUserInterfaceLayoutDirection == .rightToLeft
        caption.frame = CGRect(
            x: x + (rtl ? 0 : symbolSpace),
            y: (bounds.height - size.height) / 2,
            width: size.width,
            height: size.height
        )
        if actionStyle == .destructive {
            warning.frame = CGRect(
                x: rtl ? caption.frame.maxX + PPAlertSpace.sm : x,
                y: bounds.midY - 10,
                width: 20,
                height: 20
            )
        }
    }

    override var isEnabled: Bool { didSet { refresh() } }

    override var isHighlighted: Bool {
        didSet {
            guard oldValue != isHighlighted else { return }
            let down = isHighlighted && isEnabled
            refresh()
            onContact?(down ? self : nil)
            guard !UIAccessibility.isReduceMotionEnabled else { transform = .identity; return }
            UIView.animate(
                withDuration: down ? 0.10 : 0.18,
                delay: 0,
                options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut]
            ) {
                self.transform = down ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
            }
        }
    }

    private func refresh() {
        guard isEnabled else {
            backgroundColor = .ppSecondarySurface
            caption.textColor = .ppTextSecondary
            return
        }
        if isHighlighted {
            backgroundColor = actionStyle == .primary ? .ppPressedAction : .ppSecondarySurface
        } else {
            backgroundColor = surface
        }
        switch actionStyle {
        case .primary: caption.textColor = .white
        case .destructive: caption.textColor = PPAlertStyle.riskInk
        default: caption.textColor = .ppTextPrimary
        }
    }
}

@MainActor
private final class PPAlertField: UIView, UITextFieldDelegate, UIGestureRecognizerDelegate {
    static let codeLength = 6
    let field = UITextField()
    let verification: Bool
    var onReturn: (() -> Void)?
    var onFocus: (() -> Void)?
    var onProgress: ((Int, Bool) -> Void)?
    private var slots = [UILabel]()
    private let focusRing = UIView()
    private var lastPosition: Int?
    private var updating = false

    init(input: PPAlertInput, title: String) {
        verification = input.verification
        super.init(frame: .zero)
        semanticContentAttribute = Language.semanticAttributeForCurrentLanguage()
        isAccessibilityElement = false
        field.accessibilityIdentifier = "pp.alert.input"
        field.accessibilityLabel = input.placeholder.flatMap { $0.isEmpty ? nil : $0 } ?? title
        field.keyboardType = input.keyboard
        field.returnKeyType = .done
        field.isSecureTextEntry = input.secure
        field.text = input.initialText
        field.textAlignment = Language.alignmentForCurrentLanguage()
        field.tintColor = .ppAccentText
        field.textColor = .ppTextPrimary
        field.clearButtonMode = .whileEditing
        if input.secure {
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.spellCheckingType = .no
        }
        if verification {
            field.textContentType = .oneTimeCode
            field.autocorrectionType = .no
            field.semanticContentAttribute = .forceLeftToRight
            field.textAlignment = .center
            field.clearButtonMode = .never
            field.textColor = .clear
            field.tintColor = .clear
            for _ in 0..<Self.codeLength {
                let digit = UILabel()
                digit.isAccessibilityElement = false
                digit.textAlignment = .center
                digit.textColor = .ppTextPrimary
                digit.adjustsFontSizeToFitWidth = true
                digit.minimumScaleFactor = 0.45
                digit.layer.cornerRadius = PPAlertSpace.base
                digit.layer.cornerCurve = .continuous
                digit.clipsToBounds = true
                addSubview(digit)
                slots.append(digit)
            }
            field.addTarget(self, action: #selector(edited), for: .editingChanged)
            let tap = UITapGestureRecognizer(target: self, action: #selector(selectPosition(_:)))
            tap.delegate = self
            tap.cancelsTouchesInView = false
            field.addGestureRecognizer(tap)
        } else {
            backgroundColor = .ppSecondarySurface
            layer.cornerRadius = PPAlertCorner.medium
            layer.cornerCurve = .continuous
            field.placeholder = input.placeholder
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(focus)))
            gestureRecognizers?.first?.cancelsTouchesInView = false
        }
        focusRing.isUserInteractionEnabled = false
        focusRing.layer.cornerCurve = .continuous
        focusRing.layer.cornerRadius = verification ? PPAlertSpace.base : PPAlertCorner.medium
        addSubview(focusRing)
        addSubview(field)
        field.delegate = self
        applyType()
        updateFocus(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    @objc private func focus() {
        if !field.isFirstResponder { field.becomeFirstResponder() }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        otherGestureRecognizer is UITapGestureRecognizer
    }

    @objc private func selectPosition(_ tap: UITapGestureRecognizer) {
        let x = tap.location(in: self).x
        guard let slot = slots.indices.min(by: {
            abs(slots[$0].frame.midX - x) < abs(slots[$1].frame.midX - x)
        }) else { return }
        focus()
        // Run after UIKit has placed its caret using the invisible field's glyph widths.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.field.isFirstResponder, self.field.markedTextRange == nil else { return }
            let count = self.value.count
            self.select(from: min(count, slot), to: min(count, slot + 1))
        }
    }

    private func select(from start: Int, to end: Int) {
        guard let first = field.position(from: field.beginningOfDocument, offset: start),
              let last = field.position(from: field.beginningOfDocument, offset: end) else { return }
        field.selectedTextRange = field.textRange(from: first, to: last)
    }

    func applyType() {
        field.font = PPAlertStyle.font(18, .body, traits: traitCollection)
        let digit = UIFontMetrics(forTextStyle: .title2).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: 24, weight: .semibold),
            compatibleWith: traitCollection
        )
        for label in slots { label.font = digit }
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let lineHeight = slots.first?.font.lineHeight ?? field.font?.lineHeight ?? 0
        return CGSize(width: size.width, height: max(58, ceil(lineHeight) + PPAlertSpace.lg))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        field.frame = verification ? bounds : bounds.insetBy(dx: PPAlertSpace.base, dy: 0)
        if verification {
            let gap = bounds.width < 300 ? PPAlertSpace.xs : PPAlertSpace.sm
            let width = (bounds.width - gap * CGFloat(slots.count - 1)) / CGFloat(slots.count)
            for (index, slot) in slots.enumerated() {
                slot.frame = CGRect(x: CGFloat(index) * (width + gap), y: 0, width: width, height: bounds.height)
            }
        }
        updateFocus(animated: false)
    }

    var value: String { (field.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    var isReady: Bool {
        guard field.markedTextRange == nil else { return false }
        return !verification || (value.count == Self.codeLength && value == Self.digits(value))
    }

    private static func digits(_ string: String) -> String {
        var output = ""
        for scalar in string.unicodeScalars {
            switch scalar.value {
            case 48...57: output.unicodeScalars.append(scalar)
            case 0x0660...0x0669: output.append(String(scalar.value - 0x0660))
            case 0x06F0...0x06F9: output.append(String(scalar.value - 0x06F0))
            default: continue
            }
            if output.count > codeLength { break }
        }
        return output
    }

    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString replacement: String
    ) -> Bool {
        guard verification, textField.markedTextRange == nil, !updating else { return true }
        let current = textField.text ?? ""
        guard let span = Range(range, in: current) else { return false }
        let digits = Self.digits(replacement)
        guard replacement.isEmpty || !digits.isEmpty else { return false }
        let wholeCode = digits.count == Self.codeLength
        let next = wholeCode ? digits : current.replacingCharacters(in: span, with: digits)
        guard next.count <= Self.codeLength else { return false }
        if replacement == digits, next == current.replacingCharacters(in: span, with: replacement) { return true }
        let caret = wholeCode ? digits.count : range.location + digits.count
        updating = true
        textField.text = next
        select(from: caret, to: caret)
        updating = false
        textField.sendActions(for: .editingChanged)
        return false
    }

    @objc private func edited() {
        guard verification, !updating else { return }
        guard field.markedTextRange == nil else { onProgress?(0, false); return }
        updating = true
        defer { updating = false }
        let raw = field.text ?? ""
        let normalized = Self.digits(raw)
        let overflow = normalized.count > Self.codeLength
        let digits = overflow ? slots.compactMap { $0.text }.joined() : normalized
        if raw != digits {
            let selection = field.selectedTextRange
            func offset(_ position: UITextPosition?) -> Int {
                guard let position else { return digits.count }
                let index = field.offset(from: field.beginningOfDocument, to: position)
                let text = raw as NSString
                let prefix = text.substring(to: max(0, min(index, text.length)))
                return min(Self.digits(prefix).count, digits.count)
            }
            let start = offset(selection?.start)
            let end = offset(selection?.end)
            field.text = digits
            select(from: start, to: end)
        }
        let symbols = Array(digits)
        field.accessibilityValue = digits.isEmpty ? nil : symbols.map { String($0) }.joined(separator: " ")
        for (index, label) in slots.enumerated() {
            label.text = index < symbols.count ? String(symbols[index]) : nil
        }
        updateFocus(animated: true)
        onProgress?(digits.count, isReady)
    }

    func textFieldDidChangeSelection(_ textField: UITextField) {
        guard verification, !updating else { return }
        updateFocus(animated: true)
    }

    private func updateFocus(animated: Bool) {
        let focused = field.isFirstResponder
        let color: UIColor = focused ? .ppAccentText : .ppSurfaceBorder
        focusRing.layer.borderColor = color.resolvedColor(with: traitCollection).cgColor
        focusRing.layer.borderWidth = focused || traitCollection.accessibilityContrast == .high ? 2 : 1
        guard verification else { focusRing.frame = bounds; return }
        guard !slots.isEmpty else { return }
        let range = field.selectedTextRange
        let index = range.map { field.offset(from: field.beginningOfDocument, to: $0.start) } ?? value.count
        let end = range.map { field.offset(from: field.beginningOfDocument, to: $0.end) } ?? index
        let current = max(0, min(index, slots.count - 1))
        for (i, slot) in slots.enumerated() {
            slot.backgroundColor = (i >= index && i < end) ? .ppSoftRose : .ppSecondarySurface
        }
        focusRing.isHidden = !focused || (isReady && index == value.count)
        let target = slots[current].frame
        focusRing.bounds = CGRect(origin: .zero, size: target.size)
        focusRing.center = CGPoint(x: target.width / 2, y: target.height / 2)
        let position = CGAffineTransform(translationX: target.minX, y: target.minY)
        if animated, lastPosition != current, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.16,
                delay: 0,
                options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
            ) {
                self.focusRing.transform = position
            }
        } else {
            focusRing.transform = position
        }
        lastPosition = current
    }

    func resetMotion() {
        focusRing.layer.removeAllAnimations()
        updateFocus(animated: false)
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        updateFocus(animated: false)
        onFocus?()
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        updateFocus(animated: false)
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if isReady { onReturn?() }
        return false
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        updateFocus(animated: false)
    }
}
