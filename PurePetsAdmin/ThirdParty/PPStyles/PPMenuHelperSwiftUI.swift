//
//  PPMenuHelperSwiftUI.swift
//  PurePetsAdmin
//
//  Copied from Pure Pets Users iOS (`DesignFiles/PP/PPComponent/PPMenuHelperSwiftUI.swift`).
//  Pixel-exact SwiftUI export of the Search filter menu (`PPSearchViewController`
//  + `PPMenuHelper.m`): native iOS Liquid Glass `UIMenu` anchored via
//  `UIButton(showsMenuAsPrimaryAction: true)` + `UIDeferredMenuElement.uncached`,
//  with `Beiruti-Medium` 16pt typography, `subheadline/.small` SF Symbols,
//  locale-formatted `(count)` suffixes, native selection checkmarks, and full
//  RTL/LTR & Dynamic Type support.
//
//  File name intentionally avoids `.o` collision with Objective-C `PPMenuHelper.m`,
//  while exposing the pure-Swift `PPMenuHelper` API directly to SwiftUI views.
//

import SwiftUI
import UIKit

// MARK: - Models

public enum PPMenuHelperItemRole: Equatable, Sendable {
    case standard
    case destructive
}

public struct PPMenuHelperItem: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let systemImage: String?
    public let image: UIImage?
    public let count: Int?
    public let countText: String?
    public let showsZeroCount: Bool
    public let subtitle: String?
    public let isSelected: Bool
    public let isDisabled: Bool
    public let role: PPMenuHelperItemRole

    public init(
        id: String,
        title: String,
        systemImage: String? = nil,
        image: UIImage? = nil,
        count: Int? = nil,
        countText: String? = nil,
        showsZeroCount: Bool = true,
        subtitle: String? = nil,
        isSelected: Bool = false,
        isDisabled: Bool = false,
        role: PPMenuHelperItemRole = .standard
    ) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.image = image
        self.count = count
        self.countText = countText
        self.showsZeroCount = showsZeroCount
        self.subtitle = subtitle
        self.isSelected = isSelected
        self.isDisabled = isDisabled
        self.role = role
    }

    public func resolvedTitle(locale: Locale = PPMenuHelperTokens.currentLocale) -> String {
        if let customCount = countText?.trimmingCharacters(in: .whitespacesAndNewlines), !customCount.isEmpty {
            return "\(title) (\(customCount))"
        }
        if let count, showsZeroCount || count > 0 {
            return "\(title) (\(PPMenuHelperTokens.formattedCount(count, locale: locale)))"
        }
        return title
    }

    public func resolvedImage() -> UIImage? {
        if let image {
            return image
        }
        guard let systemImage, !systemImage.isEmpty else { return nil }
        if let symbol = UIImage(
            systemName: systemImage,
            withConfiguration: PPMenuHelperTokens.symbolConfiguration
        ) ?? UIImage(systemName: systemImage) {
            return symbol
        }
        return PPMenuHelperTokens.menuTemplateAssetImage(named: systemImage)
    }

    public static func == (lhs: PPMenuHelperItem, rhs: PPMenuHelperItem) -> Bool {
        lhs.id == rhs.id &&
            lhs.title == rhs.title &&
            lhs.systemImage == rhs.systemImage &&
            lhs.count == rhs.count &&
            lhs.countText == rhs.countText &&
            lhs.showsZeroCount == rhs.showsZeroCount &&
            lhs.subtitle == rhs.subtitle &&
            lhs.isSelected == rhs.isSelected &&
            lhs.isDisabled == rhs.isDisabled &&
            lhs.role == rhs.role
    }
}

public struct PPMenuHelperSection: Identifiable, Equatable {
    public let id: String
    public let title: String
    public let items: [PPMenuHelperItem]

    public init(
        id: String = UUID().uuidString,
        title: String = "",
        items: [PPMenuHelperItem]
    ) {
        self.id = id
        self.title = title
        self.items = items
    }
}

public struct PPMenuHelperOption<Value: Hashable>: Identifiable {
    public let value: Value
    public let title: String
    public let systemImage: String?
    public let image: UIImage?
    public let count: Int?
    public let countText: String?
    public let showsZeroCount: Bool
    public let subtitle: String?
    public let isDisabled: Bool
    public let role: PPMenuHelperItemRole

    public var id: Value { value }

    public init(
        value: Value,
        title: String,
        systemImage: String? = nil,
        image: UIImage? = nil,
        count: Int? = nil,
        countText: String? = nil,
        showsZeroCount: Bool = true,
        subtitle: String? = nil,
        isDisabled: Bool = false,
        role: PPMenuHelperItemRole = .standard
    ) {
        self.value = value
        self.title = title
        self.systemImage = systemImage
        self.image = image
        self.count = count
        self.countText = countText
        self.showsZeroCount = showsZeroCount
        self.subtitle = subtitle
        self.isDisabled = isDisabled
        self.role = role
    }
}

// MARK: - Tokens & Native UIMenu Factory

public enum PPMenuHelperTokens {
    /// Exact match to Users iOS `MenuActionTitleFont` (`Beiruti-Medium` 16pt).
    public static var actionTitleFont: UIFont {
        UIFont(name: "Beiruti-Medium", size: 16.0)
            ?? UIFont.systemFont(ofSize: 15.0, weight: .medium)
    }

    /// Exact match to `PPSearchViewController.pp_makeSegmentBadgeButtonWithTitle`.
    public static var symbolConfiguration: UIImage.SymbolConfiguration {
        UIImage.SymbolConfiguration(textStyle: .subheadline, scale: .small)
    }

    /// Fallback for custom asset-catalog template glyphs scaled optically to match `subheadline/.small` SF Symbols inside `UIMenu`.
    public static func menuTemplateAssetImage(named name: String, pointSize: CGFloat = 16.0) -> UIImage? {
        guard !name.isEmpty, let asset = UIImage(named: name) else { return nil }
        let targetSize = CGSize(width: pointSize, height: pointSize)
        let aspect = min(
            targetSize.width / max(asset.size.width, 1),
            targetSize.height / max(asset.size.height, 1)
        )
        let drawSize = CGSize(
            width: asset.size.width * aspect,
            height: asset.size.height * aspect
        )
        let origin = CGPoint(
            x: (targetSize.width - drawSize.width) * 0.5,
            y: (targetSize.height - drawSize.height) * 0.5
        )
        let format = UIGraphicsImageRendererFormat.default()
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            asset.draw(in: CGRect(origin: origin, size: drawSize))
        }
        return rendered.withRenderingMode(.alwaysTemplate)
    }

    public static let defaultFilterSymbol = "line.3.horizontal.decrease.circle"
    public static let triggerMinSize: CGFloat = 44
    public static let filterButtonCornerRadius: CGFloat = CGFloat(PPCornerSmall)
    public static let filterPillCornerRadius: CGFloat = 14

    public static var currentLocale: Locale {
        let rawCode = Language.currentLanguageCode()
        let code = rawCode.isEmpty ? (Language.isRTL() ? "ar" : "en") : rawCode
        return Locale(identifier: code)
    }

    public static func formattedCount(_ count: Int, locale: Locale = currentLocale) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        return formatter.string(from: NSNumber(value: count)) ?? "\(count)"
    }

    @MainActor
    public static func applyBrandFont(to action: UIAction, title: String? = nil) {
        let resolvedTitle = (title ?? action.title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedTitle.isEmpty else { return }
        let selector = Selector(("setAttributedTitle:"))
        guard action.responds(to: selector) else { return }
        let attributed = NSAttributedString(
            string: resolvedTitle,
            attributes: [.font: actionTitleFont]
        )
        action.setValue(attributed, forKey: "attributedTitle")
    }

    @MainActor
    public static func makeUIAction(
        for item: PPMenuHelperItem,
        locale: Locale = currentLocale,
        handler: @escaping @MainActor () -> Void
    ) -> UIAction {
        let resolvedTitle = item.resolvedTitle(locale: locale)
        var attributes: UIMenuElement.Attributes = []
        if item.role == .destructive {
            attributes.insert(.destructive)
        }
        if item.isDisabled {
            attributes.insert(.disabled)
        }

        let action = UIAction(
            title: resolvedTitle,
            image: item.resolvedImage(),
            identifier: UIAction.Identifier("pp.menu.\(item.id)"),
            discoverabilityTitle: nil,
            attributes: attributes,
            state: item.isSelected ? .on : .off
        ) { _ in
            MainActor.assumeIsolated {
                UISelectionFeedbackGenerator().selectionChanged()
                handler()
            }
        }

        if let subtitle = item.subtitle, !subtitle.isEmpty {
            action.subtitle = subtitle
        }
        applyBrandFont(to: action, title: resolvedTitle)
        return action
    }

    @MainActor
    public static func makeMenuElements(
        from sections: [PPMenuHelperSection],
        locale: Locale = currentLocale,
        onSelect: @escaping @MainActor (PPMenuHelperItem) -> Void
    ) -> [UIMenuElement] {
        let nonEmpty = sections.filter { !$0.items.isEmpty }
        guard !nonEmpty.isEmpty else { return [] }

        if nonEmpty.count == 1, nonEmpty[0].title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nonEmpty[0].items.map { item in
                makeUIAction(for: item, locale: locale) {
                    onSelect(item)
                }
            }
        }

        return nonEmpty.map { section in
            let actions = section.items.map { item in
                makeUIAction(for: item, locale: locale) {
                    onSelect(item)
                }
            }
            return UIMenu(
                title: section.title,
                options: .displayInline,
                children: actions
            )
        }
    }

    @MainActor
    public static func makeDeferredUIMenu(
        title: String = "",
        sectionsProvider: @escaping @MainActor () -> [PPMenuHelperSection],
        onSelect: @escaping @MainActor (PPMenuHelperItem) -> Void
    ) -> UIMenu {
        let deferred = UIDeferredMenuElement.uncached { completion in
            MainActor.assumeIsolated {
                let sections = sectionsProvider()
                let elements = makeMenuElements(
                    from: sections,
                    locale: currentLocale,
                    onSelect: onSelect
                )
                completion(elements)
            }
        }
        return UIMenu(title: title, children: [deferred])
    }
}

// MARK: - SwiftUI Reusable Component

@available(iOS 15.0, *)
@MainActor
public struct PPMenuHelper<Label: View>: View {
    private let menuTitle: String
    private let sectionsProvider: @MainActor () -> [PPMenuHelperSection]
    private let onSelect: @MainActor (PPMenuHelperItem) -> Void
    private let onPresentationChange: (@MainActor (Bool) -> Void)?
    private let accessibilityLabelText: String?
    private let accessibilityValueText: String?
    private let accessibilityHintText: String?
    private let accessibilityIdentifierText: String?
    private let accessibilityTraitsValue: UIAccessibilityTraits
    private let label: () -> Label

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.layoutDirection) private var layoutDirection

    public init(
        title: String = "",
        sections: @escaping @MainActor () -> [PPMenuHelperSection],
        accessibilityLabel: String? = nil,
        accessibilityValue: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil,
        accessibilityTraits: UIAccessibilityTraits = .button,
        onPresentationChange: (@MainActor (Bool) -> Void)? = nil,
        onSelect: @escaping @MainActor (PPMenuHelperItem) -> Void,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.menuTitle = title
        self.sectionsProvider = sections
        self.onSelect = onSelect
        self.onPresentationChange = onPresentationChange
        self.accessibilityLabelText = accessibilityLabel
        self.accessibilityValueText = accessibilityValue
        self.accessibilityHintText = accessibilityHint
        self.accessibilityIdentifierText = accessibilityIdentifier
        self.accessibilityTraitsValue = accessibilityTraits
        self.label = label
    }

    public init(
        title: String = "",
        sections: [PPMenuHelperSection],
        accessibilityLabel: String? = nil,
        accessibilityValue: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil,
        accessibilityTraits: UIAccessibilityTraits = .button,
        onPresentationChange: (@MainActor (Bool) -> Void)? = nil,
        onSelect: @escaping @MainActor (PPMenuHelperItem) -> Void,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.init(
            title: title,
            sections: { sections },
            accessibilityLabel: accessibilityLabel,
            accessibilityValue: accessibilityValue,
            accessibilityHint: accessibilityHint,
            accessibilityIdentifier: accessibilityIdentifier,
            accessibilityTraits: accessibilityTraits,
            onPresentationChange: onPresentationChange,
            onSelect: onSelect,
            label: label
        )
    }

    public init(
        title: String = "",
        items: @escaping @MainActor () -> [PPMenuHelperItem],
        accessibilityLabel: String? = nil,
        accessibilityValue: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil,
        accessibilityTraits: UIAccessibilityTraits = .button,
        onPresentationChange: (@MainActor (Bool) -> Void)? = nil,
        onSelect: @escaping @MainActor (PPMenuHelperItem) -> Void,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.init(
            title: title,
            sections: { [PPMenuHelperSection(id: "default", title: "", items: items())] },
            accessibilityLabel: accessibilityLabel,
            accessibilityValue: accessibilityValue,
            accessibilityHint: accessibilityHint,
            accessibilityIdentifier: accessibilityIdentifier,
            accessibilityTraits: accessibilityTraits,
            onPresentationChange: onPresentationChange,
            onSelect: onSelect,
            label: label
        )
    }

    public init(
        title: String = "",
        items: [PPMenuHelperItem],
        accessibilityLabel: String? = nil,
        accessibilityValue: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil,
        accessibilityTraits: UIAccessibilityTraits = .button,
        onPresentationChange: (@MainActor (Bool) -> Void)? = nil,
        onSelect: @escaping @MainActor (PPMenuHelperItem) -> Void,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.init(
            title: title,
            items: { items },
            accessibilityLabel: accessibilityLabel,
            accessibilityValue: accessibilityValue,
            accessibilityHint: accessibilityHint,
            accessibilityIdentifier: accessibilityIdentifier,
            accessibilityTraits: accessibilityTraits,
            onPresentationChange: onPresentationChange,
            onSelect: onSelect,
            label: label
        )
    }

    public init<Value: Hashable>(
        title: String = "",
        selection: Binding<Value>,
        options: [PPMenuHelperOption<Value>],
        accessibilityLabel: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil,
        accessibilityTraits: UIAccessibilityTraits = .button,
        onPresentationChange: (@MainActor (Bool) -> Void)? = nil,
        @ViewBuilder label: @escaping () -> Label
    ) {
        let selectedOption = options.first { $0.value == selection.wrappedValue }
        self.init(
            title: title,
            items: {
                let current = selection.wrappedValue
                return options.enumerated().map { index, option in
                    PPMenuHelperItem(
                        id: "\(index)",
                        title: option.title,
                        systemImage: option.systemImage,
                        image: option.image,
                        count: option.count,
                        countText: option.countText,
                        showsZeroCount: option.showsZeroCount,
                        subtitle: option.subtitle,
                        isSelected: option.value == current,
                        isDisabled: option.isDisabled,
                        role: option.role
                    )
                }
            },
            accessibilityLabel: accessibilityLabel,
            accessibilityValue: selectedOption?.resolvedAccessibilityValue,
            accessibilityHint: accessibilityHint,
            accessibilityIdentifier: accessibilityIdentifier,
            accessibilityTraits: accessibilityTraits,
            onPresentationChange: onPresentationChange,
            onSelect: { item in
                guard let idx = Int(item.id), options.indices.contains(idx) else { return }
                selection.wrappedValue = options[idx].value
            },
            label: label
        )
    }

    public var body: some View {
        label()
            .accessibilityHidden(true)
            .overlay {
                PPMenuHelperAnchorButton(
                    menuTitle: menuTitle,
                    sectionsProvider: sectionsProvider,
                    onSelect: onSelect,
                    onPresentationChange: onPresentationChange,
                    accessibilityLabel: accessibilityLabelText,
                    accessibilityValue: accessibilityValueText,
                    accessibilityHint: accessibilityHintText,
                    accessibilityIdentifier: accessibilityIdentifierText,
                    accessibilityTraits: accessibilityTraitsValue,
                    isEnabled: isEnabled,
                    layoutDirection: layoutDirection
                )
            }
            .opacity(isEnabled ? 1 : 0.45)
    }
}

private extension PPMenuHelperOption {
    var resolvedAccessibilityValue: String {
        if let customCount = countText?.trimmingCharacters(in: .whitespacesAndNewlines), !customCount.isEmpty {
            return "\(title), \(customCount)"
        }
        if let count, showsZeroCount || count > 0 {
            return "\(title), \(PPMenuHelperTokens.formattedCount(count))"
        }
        return title
    }
}

// MARK: - Built-in Search Filter Button & Active Filter Pill

@available(iOS 15.0, *)
public struct PPMenuHelperFilterButtonLabel: View {
    public let symbol: String
    public let isActive: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(
        symbol: String = PPMenuHelperTokens.defaultFilterSymbol,
        isActive: Bool = false
    ) {
        self.symbol = symbol
        self.isActive = isActive
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: PPMenuHelperTokens.filterButtonCornerRadius, style: .continuous)
        return ZStack(alignment: .topTrailing) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(isActive && contrast != .increased ? Color(uiColor: .ppAccentText) : Color(uiColor: .ppTextPrimary))
                .frame(width: PPMenuHelperTokens.triggerMinSize, height: PPMenuHelperTokens.triggerMinSize)
                .background(Color(uiColor: .ppSurface), in: shape)
                .overlay {
                    shape.strokeBorder(
                        contrast == .increased
                            ? Color(uiColor: .ppTextPrimary).opacity(0.62)
                            : Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.65 : 0.45),
                        lineWidth: contrast == .increased ? 1.5 : 0.5
                    )
                    .allowsHitTesting(false)
                }

            if isActive {
                Circle()
                    .fill(Color(uiColor: .ppAccentText))
                    .frame(width: 7, height: 7)
                    .padding(7)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(shape)
    }
}

@available(iOS 15.0, *)
public struct PPMenuHelperFilterPillLabel: View {
    public let title: String
    public let count: Int?
    public let showsZeroCount: Bool
    public let isSelected: Bool
    public let systemImage: String?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public init(
        title: String,
        count: Int? = nil,
        showsZeroCount: Bool = true,
        isSelected: Bool = true,
        systemImage: String? = nil
    ) {
        self.title = title
        self.count = count
        self.showsZeroCount = showsZeroCount
        self.isSelected = isSelected
        self.systemImage = systemImage
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: PPMenuHelperTokens.filterPillCornerRadius, style: .continuous)
        let tint: Color = isSelected ? Color(uiColor: .ppAccentText) : Color(uiColor: .ppTextPrimary)
        let symbolName = isSelected ? "checkmark.circle.fill" : (systemImage ?? PPMenuHelperTokens.defaultFilterSymbol)

        return HStack(spacing: 6) {
            Image(systemName: symbolName)
                .font(.subheadline.weight(.semibold))
                .imageScale(.small)
                .foregroundStyle(contrast == .increased ? Color(uiColor: .ppTextPrimary) : (isSelected ? tint : Color(uiColor: .ppTextSecondary)))

            Text(verbatim: title)
                .font(.custom("Beiruti-Bold", size: 16, relativeTo: .subheadline))
                .foregroundStyle(Color(uiColor: .ppTextPrimary))
                .lineLimit(1)

            if let count, showsZeroCount || count > 0 {
                Text(verbatim: PPMenuHelperTokens.formattedCount(count))
                    .font(.custom("Beiruti-Medium", size: 14, relativeTo: .footnote))
                    .foregroundStyle(contrast == .increased ? Color(uiColor: .ppTextPrimary) : Color(uiColor: .ppTextSecondary))
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, CGFloat(PPSpaceMD))
        .frame(minWidth: 56, minHeight: PPMenuHelperTokens.triggerMinSize)
        .background {
            shape.fill(
                isSelected
                    ? Color(uiColor: .ppAccentText).opacity(colorScheme == .dark ? 0.18 : 0.11)
                    : Color(uiColor: .ppSurface)
            )
        }
        .overlay {
            if contrast == .increased || !isSelected {
                shape.strokeBorder(
                    contrast == .increased ? Color(uiColor: .ppTextPrimary).opacity(0.62) : Color(uiColor: .ppSurfaceBorder).opacity(0.65),
                    lineWidth: contrast == .increased ? 1.5 : 0.75
                )
                .allowsHitTesting(false)
            }
        }
        .contentShape(shape)
    }
}

@available(iOS 15.0, *)
public extension PPMenuHelper where Label == PPMenuHelperFilterButtonLabel {
    /// Drop-in Search filter icon button (`44×44`, `line.3.horizontal.decrease.circle`).
    static func filterButton(
        title: String = "",
        items: @escaping @MainActor () -> [PPMenuHelperItem],
        symbol: String = PPMenuHelperTokens.defaultFilterSymbol,
        isActive: Bool = false,
        accessibilityLabel: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil,
        onPresentationChange: (@MainActor (Bool) -> Void)? = nil,
        onSelect: @escaping @MainActor (PPMenuHelperItem) -> Void
    ) -> PPMenuHelper<PPMenuHelperFilterButtonLabel> {
        PPMenuHelper(
            title: title,
            items: items,
            accessibilityLabel: accessibilityLabel,
            accessibilityHint: accessibilityHint,
            accessibilityIdentifier: accessibilityIdentifier,
            onPresentationChange: onPresentationChange,
            onSelect: onSelect
        ) {
            PPMenuHelperFilterButtonLabel(symbol: symbol, isActive: isActive)
        }
    }

    /// Binding-driven Search filter icon button.
    static func filterButton<Value: Hashable>(
        title: String = "",
        selection: Binding<Value>,
        options: [PPMenuHelperOption<Value>],
        symbol: String = PPMenuHelperTokens.defaultFilterSymbol,
        isActive: Bool = false,
        accessibilityLabel: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil
    ) -> PPMenuHelper<PPMenuHelperFilterButtonLabel> {
        PPMenuHelper(
            title: title,
            selection: selection,
            options: options,
            accessibilityLabel: accessibilityLabel,
            accessibilityHint: accessibilityHint,
            accessibilityIdentifier: accessibilityIdentifier
        ) {
            PPMenuHelperFilterButtonLabel(symbol: symbol, isActive: isActive)
        }
    }
}

@available(iOS 15.0, *)
public extension PPMenuHelper where Label == PPMenuHelperFilterPillLabel {
    /// Drop-in active scope filter pill matching the Search scope chip beside the menu.
    static func filterPill<Value: Hashable>(
        title: String = "",
        selection: Binding<Value>,
        options: [PPMenuHelperOption<Value>],
        isSelected: Bool = true,
        accessibilityLabel: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil
    ) -> PPMenuHelper<PPMenuHelperFilterPillLabel> {
        let active = options.first { $0.value == selection.wrappedValue }
        return PPMenuHelper(
            title: title,
            selection: selection,
            options: options,
            accessibilityLabel: accessibilityLabel ?? active?.title,
            accessibilityHint: accessibilityHint,
            accessibilityIdentifier: accessibilityIdentifier
        ) {
            PPMenuHelperFilterPillLabel(
                title: active?.title ?? "",
                count: active?.count,
                showsZeroCount: active?.showsZeroCount ?? true,
                isSelected: isSelected,
                systemImage: active?.systemImage
            )
        }
    }
}

// MARK: - SwiftUI View Modifiers

@available(iOS 15.0, *)
@MainActor
public extension View {
    func ppMenuHelper(
        title: String = "",
        items: @escaping @MainActor () -> [PPMenuHelperItem],
        accessibilityLabel: String? = nil,
        accessibilityValue: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil,
        accessibilityTraits: UIAccessibilityTraits = .button,
        onPresentationChange: (@MainActor (Bool) -> Void)? = nil,
        onSelect: @escaping @MainActor (PPMenuHelperItem) -> Void
    ) -> some View {
        PPMenuHelper(
            title: title,
            items: items,
            accessibilityLabel: accessibilityLabel,
            accessibilityValue: accessibilityValue,
            accessibilityHint: accessibilityHint,
            accessibilityIdentifier: accessibilityIdentifier,
            accessibilityTraits: accessibilityTraits,
            onPresentationChange: onPresentationChange,
            onSelect: onSelect
        ) {
            self
        }
    }

    func ppMenuHelper(
        title: String = "",
        items: [PPMenuHelperItem],
        accessibilityLabel: String? = nil,
        accessibilityValue: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil,
        accessibilityTraits: UIAccessibilityTraits = .button,
        onPresentationChange: (@MainActor (Bool) -> Void)? = nil,
        onSelect: @escaping @MainActor (PPMenuHelperItem) -> Void
    ) -> some View {
        ppMenuHelper(
            title: title,
            items: { items },
            accessibilityLabel: accessibilityLabel,
            accessibilityValue: accessibilityValue,
            accessibilityHint: accessibilityHint,
            accessibilityIdentifier: accessibilityIdentifier,
            accessibilityTraits: accessibilityTraits,
            onPresentationChange: onPresentationChange,
            onSelect: onSelect
        )
    }

    func ppMenuHelper(
        title: String = "",
        sections: @escaping @MainActor () -> [PPMenuHelperSection],
        accessibilityLabel: String? = nil,
        accessibilityValue: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil,
        accessibilityTraits: UIAccessibilityTraits = .button,
        onPresentationChange: (@MainActor (Bool) -> Void)? = nil,
        onSelect: @escaping @MainActor (PPMenuHelperItem) -> Void
    ) -> some View {
        PPMenuHelper(
            title: title,
            sections: sections,
            accessibilityLabel: accessibilityLabel,
            accessibilityValue: accessibilityValue,
            accessibilityHint: accessibilityHint,
            accessibilityIdentifier: accessibilityIdentifier,
            accessibilityTraits: accessibilityTraits,
            onPresentationChange: onPresentationChange,
            onSelect: onSelect
        ) {
            self
        }
    }

    func ppMenuHelper<Value: Hashable>(
        title: String = "",
        selection: Binding<Value>,
        options: [PPMenuHelperOption<Value>],
        accessibilityLabel: String? = nil,
        accessibilityHint: String? = nil,
        accessibilityIdentifier: String? = nil,
        accessibilityTraits: UIAccessibilityTraits = .button,
        onPresentationChange: (@MainActor (Bool) -> Void)? = nil
    ) -> some View {
        PPMenuHelper(
            title: title,
            selection: selection,
            options: options,
            accessibilityLabel: accessibilityLabel,
            accessibilityHint: accessibilityHint,
            accessibilityIdentifier: accessibilityIdentifier,
            accessibilityTraits: accessibilityTraits,
            onPresentationChange: onPresentationChange
        ) {
            self
        }
    }
}

// MARK: - Native UIKit Anchor Bridge

@available(iOS 15.0, *)
private struct PPMenuHelperAnchorButton: UIViewRepresentable {
    let menuTitle: String
    let sectionsProvider: @MainActor () -> [PPMenuHelperSection]
    let onSelect: @MainActor (PPMenuHelperItem) -> Void
    let onPresentationChange: (@MainActor (Bool) -> Void)?
    let accessibilityLabel: String?
    let accessibilityValue: String?
    let accessibilityHint: String?
    let accessibilityIdentifier: String?
    let accessibilityTraits: UIAccessibilityTraits
    let isEnabled: Bool
    let layoutDirection: LayoutDirection

    func makeCoordinator() -> Coordinator {
        Coordinator(
            menuTitle: menuTitle,
            sectionsProvider: sectionsProvider,
            onSelect: onSelect
        )
    }

    func makeUIView(context: Context) -> MenuAnchorButton {
        let button = MenuAnchorButton(type: .custom)
        button.backgroundColor = .clear
        button.showsMenuAsPrimaryAction = true
        button.isExclusiveTouch = true
        applyConfiguration(to: button, coordinator: context.coordinator, rebuildMenu: true)
        return button
    }

    func updateUIView(_ button: MenuAnchorButton, context: Context) {
        let titleChanged = context.coordinator.menuTitle != menuTitle
        context.coordinator.menuTitle = menuTitle
        context.coordinator.sectionsProvider = sectionsProvider
        context.coordinator.onSelect = onSelect
        applyConfiguration(to: button, coordinator: context.coordinator, rebuildMenu: titleChanged || button.menu == nil)
    }

    static func dismantleUIView(_ button: MenuAnchorButton, coordinator: Coordinator) {
        button.resetPresentationState()
        button.onPresentationChange = nil
    }

    @MainActor
    private func applyConfiguration(to button: MenuAnchorButton, coordinator: Coordinator, rebuildMenu: Bool) {
        let semantic: UISemanticContentAttribute = layoutDirection == .rightToLeft
            ? .forceRightToLeft
            : Language.semanticAttributeForCurrentLanguage()
        if button.semanticContentAttribute != semantic {
            button.semanticContentAttribute = semantic
        }
        button.onPresentationChange = onPresentationChange
        button.isEnabled = isEnabled
        if !isEnabled, button.isMenuPresented {
            button.contextMenuInteraction?.dismissMenu()
        }
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityValue = accessibilityValue
        button.accessibilityHint = accessibilityHint
        button.accessibilityIdentifier = accessibilityIdentifier
        button.accessibilityTraits = accessibilityTraits.union(.button)

        if rebuildMenu {
            button.menu = PPMenuHelperTokens.makeDeferredUIMenu(
                title: coordinator.menuTitle,
                sectionsProvider: { [weak coordinator] in
                    coordinator?.sectionsProvider() ?? []
                },
                onSelect: { [weak coordinator] item in
                    coordinator?.onSelect(item)
                }
            )
        }
    }

    final class MenuAnchorButton: UIButton {
        var onPresentationChange: (@MainActor (Bool) -> Void)?
        private(set) var isMenuPresented = false

        func setMenuPresented(_ presented: Bool) {
            guard isMenuPresented != presented else { return }
            isMenuPresented = presented
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isMenuPresented == presented else { return }
                    self.onPresentationChange?(presented)
                }
            }
        }

        func resetPresentationState() {
            guard isMenuPresented else { return }
            isMenuPresented = false
            let callback = onPresentationChange
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    callback?(false)
                }
            }
        }

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            if newWindow == nil {
                setMenuPresented(false)
            }
        }

        override func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willDisplayMenuFor configuration: UIContextMenuConfiguration,
            animator: UIContextMenuInteractionAnimating?
        ) {
            super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
            setMenuPresented(true)
        }

        override func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willEndFor configuration: UIContextMenuConfiguration,
            animator: UIContextMenuInteractionAnimating?
        ) {
            super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
            setMenuPresented(false)
        }
    }

    @MainActor
    final class Coordinator {
        var menuTitle: String
        var sectionsProvider: @MainActor () -> [PPMenuHelperSection]
        var onSelect: @MainActor (PPMenuHelperItem) -> Void

        init(
            menuTitle: String,
            sectionsProvider: @escaping @MainActor () -> [PPMenuHelperSection],
            onSelect: @escaping @MainActor (PPMenuHelperItem) -> Void
        ) {
            self.menuTitle = menuTitle
            self.sectionsProvider = sectionsProvider
            self.onSelect = onSelect
        }
    }
}
