//
//  POSFastSellView.swift
//  PurePetsAdmin
//
//  Quick sale screen: item search, cart builder, total display,
//  payment method picker (cash/card), submit button.
//
//  Live-pet selling follows the Console POS contract exactly: an
//  individually tracked live pet is never added by quantity. The operator
//  multi-selects the exact available ring/tag records through
//  `listLivePetInventoryUnits`, and the confirmed selection replaces the cart
//  line with its unitIds / unitPrices. The server re-verifies every unit.
//

import SwiftUI
import UIKit
import AVFoundation
import AudioToolbox
import FirebaseFirestore
import FirebaseFunctions
import FirebaseAuth
import Combine

// MARK: - Live Pet Inventory Contract

/// Mirrors the Infra/Console `LIVE_PET_INVENTORY_MODE.individual` token.
private let kPOSIndividualInventoryMode = "INDIVIDUAL_TRACKED"

// MARK: - POS Swift Diagnostic Logger Bridge

enum POSLogger {
    static func debug(_ event: String, category: String = "ui", message: String, metadata: [String: Any]? = nil) {
        PPPOSLogger.shared().logLevel(
            .debug,
            category: category,
            event: event,
            message: message,
            traceID: nil,
            durationMs: -1,
            metadata: metadata
        )
    }

    static func info(_ event: String, category: String = "ui", traceID: String? = nil, durationMs: Int = -1, message: String, metadata: [String: Any]? = nil) {
        PPPOSLogger.shared().logLevel(
            .info,
            category: category,
            event: event,
            message: message,
            traceID: traceID,
            durationMs: durationMs,
            metadata: metadata
        )
    }

    static func warn(_ event: String, category: String = "ui", traceID: String? = nil, message: String, metadata: [String: Any]? = nil) {
        PPPOSLogger.shared().logLevel(
            .warning,
            category: category,
            event: event,
            message: message,
            traceID: traceID,
            durationMs: -1,
            metadata: metadata
        )
    }

    static func error(_ event: String, category: String = "ui", traceID: String? = nil, durationMs: Int = -1, error: Error? = nil, message: String, metadata: [String: Any]? = nil) {
        var combined = metadata ?? [:]
        if let error {
            combined["errorDescription"] = error.localizedDescription
        }
        PPPOSLogger.shared().logLevel(
            .error,
            category: category,
            event: event,
            message: message,
            traceID: traceID,
            durationMs: durationMs,
            metadata: combined
        )
    }
}

private enum POSFastSellSpace {
    static let root = "pos.fastsell.root"
}

private struct POSTransactionContextHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Observe the ScrollView's own pan recognizer without installing a competing
/// gesture or replacing its delegate. Header layout changes cannot create pans.
private struct POSCatalogPanObserver: UIViewRepresentable {
    var onPan: (UIGestureRecognizer.State, CGPoint) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.onPan = onPan
        return probe
    }

    func updateUIView(_ uiView: Probe, context: Context) {
        uiView.onPan = onPan
        uiView.scheduleAttachment()
    }

    static func dismantleUIView(_ uiView: Probe, coordinator: ()) {
        uiView.detach()
        uiView.onPan = nil
    }

    final class Probe: UIView {
        var onPan: ((UIGestureRecognizer.State, CGPoint) -> Void)?
        private weak var observedScrollView: UIScrollView?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { scheduleAttachment() }
        }

        override func didMoveToSuperview() {
            super.didMoveToSuperview()
            scheduleAttachment()
        }

        func scheduleAttachment() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil, self.onPan != nil else { return }
                var ancestor = self.superview
                while let view = ancestor {
                    if let scrollView = view as? UIScrollView {
                        guard self.observedScrollView !== scrollView else { return }
                        self.detach()
                        self.observedScrollView = scrollView
                        scrollView.panGestureRecognizer.addTarget(self, action: #selector(self.panChanged(_:)))
                        return
                    }
                    ancestor = view.superview
                }
                self.detach()
            }
        }

        func detach() {
            observedScrollView?.panGestureRecognizer.removeTarget(self, action: #selector(panChanged(_:)))
            observedScrollView = nil
        }

        @objc private func panChanged(_ recognizer: UIPanGestureRecognizer) {
            onPan?(recognizer.state, recognizer.translation(in: window))
        }
    }
}

/// Single money authority for the POS screen.
///
/// Every displayed and submitted amount must agree with the server, because
/// `processTransaction` recomputes all money itself and rejects a mismatched
/// client assertion with `failed-precondition` ("… does not match the
/// server-calculated amount") using a half-cent tolerance.
///
/// Infra reference (`Pure Pets Infra/functions/posIntegrity.js`,
/// `functions/transactions.js`):
/// - `roundMoney(v)` → `Math.round((v + Number.EPSILON) * 100) / 100`
/// - each line total is rounded, then `subtotal = roundMoney(subtotal + lineTotal)`
///   is accumulated **per line** (transactions.js:1671)
/// - `moneyMatches` compares with `abs(a - b) < 0.005`
///
/// Rounding only the final sum, as the cart previously did, drifts from the
/// server once several lines each carry a half-cent residue, which fails an
/// otherwise valid checkout. `sum(_:)` mirrors the server's accumulation
/// exactly so an honest cart can never be rejected for a rounding artifact.
enum POSMoney {
    /// Half-cent tolerance used by Infra `moneyMatches`.
    static let matchTolerance = 0.005

    /// Server-equivalent 2-decimal rounding.
    ///
    /// Infra uses `Math.round`, which is `floor(x + 0.5)` — a half always
    /// rounds toward +∞. Swift's `.rounded()` rounds a half *away from zero*,
    /// so the two disagree on negative halves (`-10.555` → `-10.55` on the
    /// server, `-10.56` in Swift). Verified against the real
    /// `posIntegrity.roundMoney` for both signs.
    static func round(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        let scaled = (value + .ulpOfOne) * 100
        guard scaled.isFinite else { return 0 }
        return (scaled + 0.5).rounded(.down) / 100.0
    }

    /// Server-equivalent per-line accumulation: round each line, then round
    /// after every addition.
    static func sum(_ lineTotals: [Double]) -> Double {
        lineTotals.reduce(0) { running, line in
            POSMoney.round(running + POSMoney.round(line))
        }
    }

    /// True when two amounts agree within the server's tolerance.
    ///
    /// Non-finite inputs are rejected **before** rounding. `round` neutralises
    /// a non-finite value to 0, so checking after it made `matches(NaN, NaN)`
    /// report agreement — while Infra's `moneyMatches` returns false, because
    /// it applies `Number.isFinite` to `roundMoney`'s own NaN result. Two
    /// unusable amounts must never be treated as equal.
    static func matches(_ lhs: Double, _ rhs: Double) -> Bool {
        guard lhs.isFinite, rhs.isFinite else { return false }
        return abs(POSMoney.round(lhs) - POSMoney.round(rhs)) < matchTolerance
    }

    /// Minor units for the wire contract (`assertedGroupPriceMinor`, `lineTotalMinor`).
    ///
    /// An amount that cannot be represented is not an amount: it yields 0
    /// rather than a fabricated `Int.max`, matching how `round` neutralises an
    /// overflowing value. Converting an out-of-range `Double` to `Int` is a
    /// hard trap in Swift, so a malformed catalog or inventory-unit price would
    /// otherwise crash the till while building the checkout payload.
    ///
    /// Fail-closed either way: the server recomputes from its own catalog and
    /// rejects the same corrupt value with `POS_PRICE_DISCREPANCY` or
    /// "Product has no valid canonical price", which the operator can act on.
    static func minorUnits(_ value: Double) -> Int {
        let scaled = (POSMoney.round(value) * 100).rounded()
        guard scaled.isFinite,
              scaled > Double(Int.min),
              scaled < Double(Int.max) else { return 0 }
        return Int(scaled)
    }

    /// Single parser for every operator-entered money field (cash tender,
    /// fixed discount).
    ///
    /// Arabic is the primary language, so an operator can legitimately type
    /// Arabic-Indic digits (`١٢٣`) and the Arabic decimal separator (`٫`).
    /// Parsing those with a plain `Double(_:)` yields 0, which silently
    /// disables the confirm control with no explanation. Digits are normalised
    /// first via the shared `normalizedEnglishDigits`, then both Arabic and
    /// Latin decimal separators are accepted.
    static func parse(_ text: String) -> Double {
        let normalized = text
            .normalizedEnglishDigits
            .replacingOccurrences(of: "٫", with: ".")
            .replacingOccurrences(of: "٬", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return 0 }
        if let value = Double(normalized), value.isFinite { return value }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        guard let value = formatter.number(from: normalized)?.doubleValue, value.isFinite else { return 0 }
        return value
    }
}

extension PetAccessory {
    /// Console parity: `isIndividuallyTrackedLiveProduct`.
    var pos_isIndividuallyTrackedLivePet: Bool {
        isLivePet && (inventoryMode?.uppercased() == kPOSIndividualInventoryMode)
    }

    /// Authoritative stock for the active branch, honoring branchInventory documents
    /// for all product types (accessories, food, live pets, medicines) without global consumer leaks.
    @MainActor
    func pos_branchStock(activeBranch: String? = nil) -> Int {
        let projection = PPBranchInventoryService.shared
        let resolvedBranch = PPBranchInventoryResolver.resolveWorkingBranchID(
            explicitBranchID: activeBranch,
            activeBranchID: BranchContextStore.shared.activeBranch?.branchID,
            systemDefaultBranchID: BranchContextStore.shared.systemDefaultBranch?.branchID,
            availableBranchIDs: BranchContextStore.shared.availableBranches.map(\.branchID),
            needsBranchSelection: BranchContextStore.shared.needsBranchSelection
        )
        let record = (resolvedBranch != nil && PPBranchInventoryResolver.canonicalBranchID(projection.currentBranchId) == resolvedBranch)
            ? projection.inventory(for: accessoryID)
            : nil
        let homeBranch = (branchID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? branchID : storeID)
        return PPBranchInventoryResolver.resolvePOSBranchStock(
            catalogActive: active,
            isBlocked: isBlocked,
            isDeleted: isDeleted,
            isDisabled: isDisabled,
            isArchived: isArchived,
            catalogQuantity: quantity,
            itemHomeBranchID: homeBranch,
            activeBranchID: resolvedBranch,
            projectionBranchID: projection.currentBranchId,
            branchRecord: record
        )
    }

    /// Console parity: `isPosCatalogSellable` (per active branch).
    @MainActor
    var pos_isSellable: Bool {
        pos_branchStock() > 0
    }

    /// The canonical catalog unit price the server validates against.
    ///
    /// `posIntegrity.canonicalCatalogUnitPrice` resolves
    /// `finalPrice ?? sellPrice ?? price`, so submitting the pre-discount
    /// `price` fails `assertPriceAssertion` for any discounted item with
    /// "Submitted unit price does not match the canonical catalog price".
    /// `finalPrice` is a computed getter that applies percent/amount discounts.
    @MainActor
    var pos_canonicalUnitPrice: Double {
        let discounted = finalPrice.doubleValue
        let base = (discounted > 0) ? discounted : price.doubleValue
        return PPBranchInventoryService.shared.effectiveSellingPrice(for: accessoryID, fallbackPrice: base)
    }

    /// Matches query using progressive normalized multi-token, code, variant, and category matching.
    func pos_matchesSearch(_ rawQuery: String) -> Bool {
        POSCatalogSearchEngine.matches(item: self, rawQuery: rawQuery)
    }
}

// MARK: - Progressive Arabic/English Search & Ranking Engine

enum POSFastSellViewNormalization {
    private static let arabicDiacritics: Set<UInt32> = [
        0x064B, 0x064C, 0x064D, 0x064E,
        0x064F, 0x0650, 0x0651, 0x0652,
        0x0653, 0x0654, 0x0655, 0x0670
    ]
    private static let spaceScalar: Unicode.Scalar = " "
    private static let alefScalar: Unicode.Scalar = "ا"
    private static let haScalar: Unicode.Scalar = "ه"
    private static let yaScalar: Unicode.Scalar = "ي"

    static func normalize(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "" }

        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(trimmed.unicodeScalars.count)
        var lastWasSpace = false

        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if arabicDiacritics.contains(v) || v == 0x0640 {
                continue
            }
            if scalar.properties.isWhitespace {
                if !lastWasSpace {
                    scalars.append(spaceScalar)
                    lastWasSpace = true
                }
                continue
            }
            lastWasSpace = false

            switch v {
            case 0x0660...0x0669:
                if let ascii = Unicode.Scalar(0x0030 + (v - 0x0660)) {
                    scalars.append(ascii)
                }
            case 0x06F0...0x06F9:
                if let ascii = Unicode.Scalar(0x0030 + (v - 0x06F0)) {
                    scalars.append(ascii)
                }
            case 0x0623, 0x0625, 0x0622, 0x0671:
                scalars.append(alefScalar)
            case 0x0629:
                scalars.append(haScalar)
            case 0x0649:
                scalars.append(yaScalar)
            default:
                scalars.append(scalar)
            }
        }

        return String(scalars).trimmingCharacters(in: .whitespaces)
    }

    static func tokenize(_ normalizedText: String) -> [String] {
        guard !normalizedText.isEmpty else { return [] }
        return normalizedText
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
    }
}

struct POSCatalogSearchIndexEntry: Sendable {
    let barcode: String
    let groupBarcodes: [String]
    let sku: String
    let accessoryID: String
    let name: String
    let nameEn: String
    let searchTitle: String
    let nameWords: [String]
    let optionText: String
    let optionWords: [String]
    let categoryText: String
    let combinedHaystack: String
    let compactHaystack: String
}

enum POSCatalogSearchEngine {
    private static func extractedText(from value: Any?) -> [String] {
        if let s = value as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [trimmed]
        }
        if let dict = value as? [AnyHashable: Any] {
            return dict.values.compactMap { v -> String? in
                guard let str = v as? String else { return nil }
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
        }
        return []
    }

    static func makeIndexEntry(for item: PetAccessory) -> POSCatalogSearchIndexEntry {
        let barcode = POSFastSellViewNormalization.normalize(item.barcode ?? "")
        var groupBarcodes: [String] = []
        var groupNames: [String] = []

        if let rawGroups = item.quantityGroups {
            for dict in rawGroups {
                let rawBarcode = POSGroupFieldParser.string(dict["barcode"])
                if !rawBarcode.isEmpty {
                    groupBarcodes.append(POSFastSellViewNormalization.normalize(rawBarcode))
                }
                let gAr = POSGroupFieldParser.string(dict["nameAr"] ?? dict["name_ar"] ?? dict["name"])
                let gEn = POSGroupFieldParser.string(dict["nameEn"] ?? dict["name_en"])
                if !gAr.isEmpty { groupNames.append(POSFastSellViewNormalization.normalize(gAr)) }
                if !gEn.isEmpty { groupNames.append(POSFastSellViewNormalization.normalize(gEn)) }
            }
        }

        let sku = POSFastSellViewNormalization.normalize(item.sku ?? "")
        let accessoryID = POSFastSellViewNormalization.normalize(item.accessoryID)
        let name = POSFastSellViewNormalization.normalize(item.name)
        let nameEn = POSFastSellViewNormalization.normalize(item.nameEn ?? "")
        let searchTitle = POSFastSellViewNormalization.normalize(item.searchTitle)

        var wordSet: [String] = []
        wordSet.append(contentsOf: POSFastSellViewNormalization.tokenize(name))
        wordSet.append(contentsOf: POSFastSellViewNormalization.tokenize(nameEn))
        wordSet.append(contentsOf: POSFastSellViewNormalization.tokenize(searchTitle))

        var optionParts: [String] = []
        if let color = item.pos_variantColor {
            optionParts.append(POSFastSellViewNormalization.normalize(color.nameAr))
            optionParts.append(POSFastSellViewNormalization.normalize(color.nameEn))
            optionParts.append(POSFastSellViewNormalization.normalize(color.identifier))
        }
        if let size = item.size, !size.isEmpty {
            optionParts.append(POSFastSellViewNormalization.normalize(size))
        }
        if let weight = item.weightText, !weight.isEmpty {
            optionParts.append(POSFastSellViewNormalization.normalize(weight))
        }
        if let smartDesc = item.pos_smartVariantDescription, !smartDesc.isEmpty {
            optionParts.append(POSFastSellViewNormalization.normalize(smartDesc))
        }
        if let combo = item.variantCombinationKey, !combo.isEmpty {
            optionParts.append(POSFastSellViewNormalization.normalize(combo.replacingOccurrences(of: "=", with: " ").replacingOccurrences(of: "|", with: " ")))
        }
        if let snapshot = item.selectedOptionsSnapshot {
            for opt in snapshot {
                for raw in extractedText(from: opt["optionName"]) + extractedText(from: opt["valueName"]) {
                    optionParts.append(POSFastSellViewNormalization.normalize(raw))
                }
            }
        }
        if let selectedOpts = item.selectedOptions {
            for (k, v) in selectedOpts {
                optionParts.append(POSFastSellViewNormalization.normalize(k))
                for raw in extractedText(from: v) {
                    optionParts.append(POSFastSellViewNormalization.normalize(raw))
                }
            }
        }
        optionParts.append(contentsOf: groupNames)

        let cleanOptionParts = optionParts.filter { !$0.isEmpty }
        let optionText = cleanOptionParts.joined(separator: " ")
        let optionWords = POSFastSellViewNormalization.tokenize(optionText)

        var categoryParts: [String] = []
        if let catName = item.accessoryCategoryName, !catName.isEmpty {
            categoryParts.append(POSFastSellViewNormalization.normalize(catName))
        }
        if let cat = item.category, !cat.isEmpty {
            categoryParts.append(POSFastSellViewNormalization.normalize(cat))
        }
        if item.isLivePet {
            categoryParts.append("live pet live pets حيوان حيوانات حيه")
        } else if item.isFood {
            categoryParts.append("food طعام اكل غذاء")
        } else if item.isPetMedicine {
            categoryParts.append("medicine pharmacy دواء ادويه صيدليه")
        } else {
            categoryParts.append("accessory accessories اكسسوار اكسسوارات")
        }
        let categoryText = categoryParts.filter { !$0.isEmpty }.joined(separator: " ")

        let combinedParts = [
            name, nameEn, searchTitle,
            optionText, categoryText,
            sku, barcode, accessoryID
        ] + groupBarcodes
        let combinedHaystack = combinedParts.filter { !$0.isEmpty }.joined(separator: " ")
        let compactHaystack = combinedHaystack.replacingOccurrences(of: " ", with: "")

        return POSCatalogSearchIndexEntry(
            barcode: barcode,
            groupBarcodes: groupBarcodes,
            sku: sku,
            accessoryID: accessoryID,
            name: name,
            nameEn: nameEn,
            searchTitle: searchTitle,
            nameWords: wordSet,
            optionText: optionText,
            optionWords: optionWords,
            categoryText: categoryText,
            combinedHaystack: combinedHaystack,
            compactHaystack: compactHaystack
        )
    }

    static func matches(item: PetAccessory, rawQuery: String) -> Bool {
        let normQ = POSFastSellViewNormalization.normalize(rawQuery)
        guard !normQ.isEmpty else { return true }
        let tokens = POSFastSellViewNormalization.tokenize(normQ)
        let entry = makeIndexEntry(for: item)
        return matchScore(
            entry: entry,
            isDefaultVariant: item.isDefaultVariant,
            normQuery: normQ,
            tokens: tokens
        ) > 0
    }

    static func matchScore(
        entry: POSCatalogSearchIndexEntry,
        isDefaultVariant: Bool,
        normQuery: String,
        tokens: [String]
    ) -> Int {
        guard !normQuery.isEmpty else { return 0 }

        var codeScore = 0
        // 1. Exact Barcode or Sell-Unit Barcode
        if (!entry.barcode.isEmpty && entry.barcode == normQuery) ||
           entry.groupBarcodes.contains(normQuery) {
            codeScore = 100_000
        } else if !entry.sku.isEmpty && entry.sku == normQuery {
            codeScore = 92_000
        } else if !entry.accessoryID.isEmpty && entry.accessoryID == normQuery {
            codeScore = 86_000
        } else if (!entry.barcode.isEmpty && entry.barcode.hasPrefix(normQuery)) ||
                  entry.groupBarcodes.contains(where: { $0.hasPrefix(normQuery) }) {
            codeScore = 78_000
        } else if (!entry.barcode.isEmpty && entry.barcode.contains(normQuery)) ||
                  entry.groupBarcodes.contains(where: { $0.contains(normQuery) }) {
            codeScore = 72_000
        } else if (!entry.sku.isEmpty && entry.sku.hasPrefix(normQuery)) ||
                  (!entry.accessoryID.isEmpty && entry.accessoryID.hasPrefix(normQuery)) {
            codeScore = 68_000
        } else if (!entry.sku.isEmpty && entry.sku.contains(normQuery)) ||
                  (!entry.accessoryID.isEmpty && entry.accessoryID.contains(normQuery)) {
            codeScore = 62_000
        }

        if codeScore > 0 {
            return codeScore + (isDefaultVariant ? 50 : 0)
        }

        // 2. Product Name / Title Progressive Scoring
        var titleScore = 0
        if (!entry.name.isEmpty && entry.name == normQuery) ||
           (!entry.nameEn.isEmpty && entry.nameEn == normQuery) {
            titleScore = 58_000
        } else if (!entry.name.isEmpty && entry.name.hasPrefix(normQuery)) ||
                  (!entry.nameEn.isEmpty && entry.nameEn.hasPrefix(normQuery)) {
            titleScore = 50_000
        } else if entry.nameWords.contains(where: { $0.hasPrefix(normQuery) }) {
            titleScore = 44_000
        } else if (!entry.name.isEmpty && entry.name.contains(normQuery)) ||
                  (!entry.nameEn.isEmpty && entry.nameEn.contains(normQuery)) ||
                  (!entry.searchTitle.isEmpty && entry.searchTitle.contains(normQuery)) {
            titleScore = 34_000
        }

        // 3. Variant Option & Unit Naming Scoring
        var optionScore = 0
        if !entry.optionText.isEmpty {
            if entry.optionWords.contains(normQuery) {
                optionScore = 52_000
            } else if entry.optionWords.contains(where: { $0.hasPrefix(normQuery) }) {
                optionScore = 41_000
            } else if entry.optionText.contains(normQuery) {
                optionScore = 36_000
            }
        }

        // 4. Category / Type Match
        var categoryScore = 0
        if !entry.categoryText.isEmpty && entry.categoryText.contains(normQuery) {
            categoryScore = 20_000
        }

        // 5. Progressive Multi-Token & Compact Matching
        var tokenScore = 0
        if tokens.count > 1 && tokens.allSatisfy({ entry.combinedHaystack.contains($0) }) {
            var bonus = 0
            for token in tokens {
                if entry.nameWords.contains(where: { $0 == token }) {
                    bonus += 2_000
                } else if entry.nameWords.contains(where: { $0.hasPrefix(token) }) {
                    bonus += 1_500
                } else if entry.optionWords.contains(where: { $0.hasPrefix(token) }) {
                    bonus += 1_000
                } else {
                    bonus += 400
                }
            }
            tokenScore = 26_000 + bonus
        } else {
            let compactQ = normQuery.replacingOccurrences(of: " ", with: "")
            if compactQ.count >= 3 && entry.compactHaystack.contains(compactQ) {
                tokenScore = 22_000
            }
        }

        let best = max(titleScore, max(optionScore, max(categoryScore, tokenScore)))
        guard best > 0 else { return 0 }
        return best + (isDefaultVariant ? 50 : 0)
    }
}

// MARK: - Catalog Display Item (Family / Single)

enum POSCatalogDisplayItem: Identifiable {
    case single(PetAccessory)
    case family(familyId: String, members: [PetAccessory], primary: PetAccessory)

    var id: String {
        switch self {
        case .single(let item): return "item:\(item.accessoryID)"
        case .family(let familyId, _, _): return "family:\(familyId)"
        }
    }

    var primaryAccessory: PetAccessory {
        switch self {
        case .single(let item): return item
        case .family(_, _, let primary): return primary
        }
    }

    var isFamily: Bool {
        switch self {
        case .single: return false
        case .family: return true
        }
    }

    var members: [PetAccessory] {
        switch self {
        case .single(let item): return [item]
        case .family(_, let members, _): return members
        }
    }

    @MainActor
    var totalBranchStock: Int {
        switch self {
        case .single(let item):
            return item.pos_branchStock()
        case .family(_, let members, _):
            return members.reduce(0) { $0 + $1.pos_branchStock() }
        }
    }

    @MainActor
    var isSellable: Bool {
        switch self {
        case .single(let item):
            return item.pos_isSellable
        case .family(_, let members, _):
            return members.contains { $0.pos_isSellable }
        }
    }

    /// Unique color palette of the family members that have genuine color attributes.
    var variantColors: [PPAccessoryVariantColor] {
        var seen = Set<String>()
        var list: [PPAccessoryVariantColor] = []
        for m in members where m.pos_hasRealColor {
            if let color = m.pos_variantColor, !seen.contains(color.identifier) {
                seen.insert(color.identifier)
                list.append(color)
            }
        }
        return list
    }

    /// Detected variant dimension for this item or family.
    var dimension: PPAccessoryVariantDimensionType {
        switch self {
        case .single(let item):
            return item.pos_variantDimension
        case .family(_, let members, _):
            return PetAccessory.detectFamilyDimension(members: members)
        }
    }

    /// SF Symbol icon name appropriate for this item's dimension.
    var dimensionIconName: String {
        dimension.sfSymbolName
    }
}

// MARK: - Catalog Filter Rail

/// Console parity: the POS fast-lane product type rail
/// Console parity: the POS fast-lane product type filter
/// (All / Accessories / Food / Pet Medicines / Live Pets).
enum POSCatalogFilter: String, CaseIterable, Identifiable {
    case all
    case accessories
    case food
    case medicine
    case livePets

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .all: return "POS_CatalogTypeAll"
        case .accessories: return "POS_CatalogTypeAccessories"
        case .food: return "POS_CatalogTypeFood"
        case .medicine: return "POS_CatalogTypeMedicine"
        case .livePets: return "POS_CatalogTypeLivePets"
        }
    }

    var fallbackTitle: String {
        switch self {
        case .all: return "الكل"
        case .accessories: return "إكسسوارات"
        case .food: return "طعام"
        case .medicine: return "أدوية"
        case .livePets: return "حيوانات حية"
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .accessories: return "bag.fill"
        case .food: return "fork.knife"
        case .medicine: return "cross.case.fill"
        case .livePets: return "pawprint.fill"
        }
    }

    var accentColor: Color {
        switch self {
        case .all: return AdminSurface.primary
        case .accessories: return Color(uiColor: .ppQuickActionShopping)
        case .food: return Color(uiColor: .ppPremiumAccent)
        case .medicine: return Color(uiColor: .ppQuickActionServices)
        case .livePets: return Color(uiColor: .ppQuickActionAnimals)
        }
    }

    func matches(_ accessory: PetAccessory) -> Bool {
        switch self {
        case .all: return true
        case .accessories: return !accessory.isFood && !accessory.isLivePet && !accessory.isPetMedicine
        case .food: return accessory.isFood
        case .medicine: return accessory.isPetMedicine
        case .livePets: return accessory.isLivePet
        }
    }

    static func category(for accessory: PetAccessory) -> POSCatalogFilter {
        if accessory.isLivePet { return .livePets }
        if accessory.isPetMedicine { return .medicine }
        if accessory.isFood { return .food }
        return .accessories
    }

    var bitMask: Int {
        switch self {
        case .all: return 0b1111
        case .accessories: return 1 << 0
        case .food: return 1 << 1
        case .medicine: return 1 << 2
        case .livePets: return 1 << 3
        }
    }
}

// MARK: - POS Cart Item

enum POSSalesChannel: String, CaseIterable, Identifiable {
    case retail = "retail"
    case wholesale = "wholesale"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .retail:
            return Language.get("POS_Channel_Retail", alter: "قطاعي")
        case .wholesale:
            return Language.get("POS_Channel_Wholesale", alter: "جملة")
        }
    }

    var symbol: String {
        switch self {
        case .retail: return "circle.on.square.intersection.dotted"
        case .wholesale: return "shippingbox.fill"
        }
    }
}

struct POSQuantityGroupInfo: Equatable, Identifiable {
    let id: String
    let nameAr: String
    let nameEn: String
    let unitsPerGroup: Int
    let barcode: String
    let active: Bool
    let retailEnabled: Bool
    let wholesaleEnabled: Bool
    let defaultForRetail: Bool
    let defaultForWholesale: Bool
    let retailPriceMinor: Int?
    let wholesalePriceMinor: Int?
    let sortOrder: Int

    init(
        id: String,
        nameAr: String,
        nameEn: String,
        unitsPerGroup: Int,
        barcode: String = "",
        active: Bool = true,
        retailEnabled: Bool = false,
        wholesaleEnabled: Bool = false,
        defaultForRetail: Bool = false,
        defaultForWholesale: Bool = false,
        retailPriceMinor: Int? = nil,
        wholesalePriceMinor: Int? = nil,
        sortOrder: Int = 0
    ) {
        self.id = id
        self.nameAr = nameAr
        self.nameEn = nameEn
        self.unitsPerGroup = unitsPerGroup
        self.barcode = barcode
        self.active = active
        self.retailEnabled = retailEnabled
        self.wholesaleEnabled = wholesaleEnabled
        self.defaultForRetail = defaultForRetail
        self.defaultForWholesale = defaultForWholesale
        self.retailPriceMinor = retailPriceMinor
        self.wholesalePriceMinor = wholesalePriceMinor
        self.sortOrder = sortOrder
    }

    var retailPrice: Double {
        if let minor = retailPriceMinor, minor > 0 {
            return Double(minor) / 100.0
        }
        return 0.0
    }

    var wholesalePrice: Double {
        if let minor = wholesalePriceMinor, minor > 0 {
            return Double(minor) / 100.0
        }
        return 0.0
    }

    var localizedName: String {
        Language.isRTL()
            ? (nameAr.isEmpty ? nameEn : nameAr)
            : (nameEn.isEmpty ? nameAr : nameEn)
    }
}

private func posSafeInt(_ value: Double, fallback: Int = 0) -> Int {
    guard value.isFinite else { return fallback }
    let bound = 9_000_000_000_000_000.0
    let clamped = Swift.min(Swift.max(value, -bound), bound)
    return Int(clamped)
}

private enum POSGroupFieldParser {
    static func string(_ val: Any?) -> String {
        if let s = val as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = val as? NSNumber { return n.stringValue }
        return ""
    }

    static func bool(_ val: Any?, defaultVal: Bool = false) -> Bool {
        guard let val = val else { return defaultVal }
        if let b = val as? Bool { return b }
        if let n = val as? NSNumber { return n.boolValue }
        if let s = val as? String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower == "true" || lower == "1" || lower == "yes" { return true }
            if lower == "false" || lower == "0" || lower == "no" { return false }
        }
        return defaultVal
    }

    static func int(_ val: Any?) -> Int? {
        guard let val = val else { return nil }
        if let i = val as? Int { return i }
        if let n = val as? NSNumber { return n.intValue }
        if let d = val as? Double, d.isFinite {
            let bound = 9_000_000_000_000_000.0
            let clamped = Swift.min(Swift.max(d, -bound), bound)
            return Int(clamped)
        }
        if let s = val as? String, let parsed = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) { return parsed }
        return nil
    }

    static func double(_ val: Any?) -> Double? {
        guard let val = val else { return nil }
        if let d = val as? Double, d.isFinite { return d }
        if let n = val as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let i = val as? Int { return Double(i) }
        if let s = val as? String, let parsed = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)), parsed.isFinite { return parsed }
        return nil
    }
}

@MainActor
extension PetAccessory {
    func pos_allQuantityGroups() -> [POSQuantityGroupInfo] {
        if let rawGroups = quantityGroups, !rawGroups.isEmpty {
            var result: [POSQuantityGroupInfo] = []
            for (idx, dict) in rawGroups.enumerated() {
                let id = POSGroupFieldParser.string(dict["id"])
                guard !id.isEmpty else { continue }
                let nameAr = POSGroupFieldParser.string(dict["nameAr"] ?? dict["name_ar"] ?? dict["name"])
                let nameEn = POSGroupFieldParser.string(dict["nameEn"] ?? dict["name_en"] ?? id)
                let units = max(1, POSGroupFieldParser.int(dict["unitsPerGroup"]) ?? 1)
                let barcode = POSGroupFieldParser.string(dict["barcode"])
                let active = POSGroupFieldParser.bool(dict["active"], defaultVal: true)
                let retailEnabled = POSGroupFieldParser.bool(dict["retailEnabled"], defaultVal: false)
                let wholesaleEnabled = POSGroupFieldParser.bool(dict["wholesaleEnabled"], defaultVal: false)
                let defaultForRetail = POSGroupFieldParser.bool(dict["defaultForRetail"], defaultVal: false)
                let defaultForWholesale = POSGroupFieldParser.bool(dict["defaultForWholesale"], defaultVal: false)
                let sortOrder = POSGroupFieldParser.int(dict["sortOrder"]) ?? idx

                var rMinor = POSGroupFieldParser.int(dict["retailPriceMinor"] ?? dict["retail_price_minor"] ?? dict["priceMinor"])
                if rMinor == nil, let rMajor = POSGroupFieldParser.double(dict["retailPrice"] ?? dict["retail_price"] ?? dict["price"]) {
                    rMinor = POSMoney.minorUnits(rMajor)
                }

                var wMinor = POSGroupFieldParser.int(dict["wholesalePriceMinor"] ?? dict["wholesale_price_minor"])
                if wMinor == nil, let wMajor = POSGroupFieldParser.double(dict["wholesalePrice"] ?? dict["wholesale_price"]) {
                    wMinor = POSMoney.minorUnits(wMajor)
                }

                result.append(POSQuantityGroupInfo(
                    id: id,
                    nameAr: nameAr.isEmpty ? (nameEn.isEmpty ? id : nameEn) : nameAr,
                    nameEn: nameEn.isEmpty ? (nameAr.isEmpty ? id : nameAr) : nameEn,
                    unitsPerGroup: units,
                    barcode: barcode,
                    active: active,
                    retailEnabled: retailEnabled,
                    wholesaleEnabled: wholesaleEnabled,
                    defaultForRetail: defaultForRetail,
                    defaultForWholesale: defaultForWholesale,
                    retailPriceMinor: rMinor,
                    wholesalePriceMinor: wMinor,
                    sortOrder: sortOrder
                ))
            }
            if !result.isEmpty {
                return result.sorted {
                    if $0.sortOrder != $1.sortOrder { return $0.sortOrder < $1.sortOrder }
                    return $0.unitsPerGroup < $1.unitsPerGroup
                }
            }
        }

        // Fallback single group (mirrors buildLegacyCommerceFallback in commerceDomain.js)
        let retailPrice = pos_canonicalUnitPrice
        let retailMinor = POSMoney.minorUnits(retailPrice)
        let rawWholesale = wholesalePrice?.doubleValue ?? 0.0
        let hasWholesale = rawWholesale > 0.0
        let wholesaleMinor = hasWholesale ? POSMoney.minorUnits(rawWholesale) : nil

        return [
            POSQuantityGroupInfo(
                id: "single",
                nameAr: "حبة",
                nameEn: "Single",
                unitsPerGroup: 1,
                barcode: barcode ?? "",
                active: true,
                retailEnabled: true,
                wholesaleEnabled: hasWholesale,
                defaultForRetail: true,
                defaultForWholesale: hasWholesale,
                retailPriceMinor: retailMinor,
                wholesalePriceMinor: wholesaleMinor,
                sortOrder: 0
            )
        ]
    }

    func pos_eligibleQuantityGroups(for channel: POSSalesChannel) -> [POSQuantityGroupInfo] {
        let all = pos_allQuantityGroups().filter { $0.active }
        switch channel {
        case .retail:
            return all.filter { $0.retailEnabled }
        case .wholesale:
            return all.filter { $0.wholesaleEnabled }
        }
    }

    func pos_hasMultipleSellUnits(for channel: POSSalesChannel) -> Bool {
        guard !isLivePet else { return false }
        return pos_eligibleQuantityGroups(for: channel).count > 1
    }

    func pos_defaultWholesaleGroup() -> POSQuantityGroupInfo? {
        guard (!isLivePet || !pos_isIndividuallyTrackedLivePet) && !isPetMedicine else { return nil }
        let groups = pos_allQuantityGroups().filter { $0.active && $0.wholesaleEnabled }
        guard !groups.isEmpty else { return nil }
        return groups.first(where: { $0.defaultForWholesale }) ?? groups.first
    }

    func pos_defaultRetailGroup() -> POSQuantityGroupInfo {
        let groups = pos_allQuantityGroups().filter { $0.active && $0.retailEnabled }
        if let matched = groups.first(where: { $0.defaultForRetail }) ?? groups.first {
            return matched
        }
        return POSQuantityGroupInfo(
            id: "single",
            nameAr: "حبة",
            nameEn: "Single",
            unitsPerGroup: 1,
            barcode: barcode ?? "",
            active: true,
            retailEnabled: true,
            wholesaleEnabled: false,
            defaultForRetail: true,
            defaultForWholesale: false,
            retailPriceMinor: POSMoney.minorUnits(pos_canonicalUnitPrice),
            wholesalePriceMinor: nil,
            sortOrder: 0
        )
    }

    var pos_supportsWholesale: Bool {
        pos_defaultWholesaleGroup() != nil
    }

    func pos_wholesalePrice() -> Double {
        pos_defaultWholesaleGroup()?.wholesalePrice ?? 0.0
    }

    var pos_safeImageURLs: [String] {
        if let urls = value(forKey: "imageURLsArray") as? [String] {
            return urls
        }
        return []
    }
}

struct POSCartItem: Identifiable, Equatable {
    let id = UUID()
    /// A **frozen** copy of the product, taken when the line was added.
    ///
    /// This deliberately is not the live `PetAccessory` from the catalog
    /// listener. Holding the live object meant an edit to the product mid-sale —
    /// a price change, a rename, a new primary image — silently mutated the open
    /// cart and the figures `lineTotal` and `unitPriceDisplay` derive from it.
    ///
    /// Freezing at insertion fixes that without changing any pricing logic. Live
    /// stock is unaffected: `pos_branchStock()` resolves through
    /// `PPBranchInventoryService` by `accessoryID`, so the branch projection
    /// stays authoritative and only its fallback is frozen.
    let accessory: PetAccessory
    var quantity: Int = 1 // groupQuantity

    // Commercial Channel & Quantity Groups V2
    var salesChannel: String = "retail"
    var quantityGroupID: String = "single"
    var quantityGroupNameAr: String = "حبة"
    var quantityGroupNameEn: String = "Single"
    var unitsPerGroup: Int = 1
    var unitGroupPrice: Double = 0
    var unitGroupPriceMinor: Int = 0

    var baseUnitQuantity: Int {
        quantity * max(1, unitsPerGroup)
    }

    var totalQuantity: Int {
        baseUnitQuantity
    }

    /// Populated only for individually tracked live pets.
    var inventoryMode: String? = nil
    var unitIDs: [String] = []
    var unitRingTags: [String] = []
    var unitPrices: [[String: Any]] = []
    var unitSubSubKinds: [String] = []
    var unitSubSubKindItems: [String] = []

    var isIndividuallyTracked: Bool { inventoryMode == kPOSIndividualInventoryMode }

    var localizedGroupName: String {
        Language.isRTL()
            ? (quantityGroupNameAr.isEmpty ? quantityGroupNameEn : quantityGroupNameAr)
            : (quantityGroupNameEn.isEmpty ? quantityGroupNameAr : quantityGroupNameEn)
    }

    /// Exact-unit lines total the selected animals, never quantity × catalog price.
    ///
    /// Rounded to the server's money precision so the cart subtotal that
    /// `POSMoney.sum` builds matches Infra's per-line accumulation.
    @MainActor
    var lineTotal: Double {
        if isIndividuallyTracked {
            return POSMoney.round(unitPrices.reduce(0) { $0 + POSCartItem.unitPrice(from: $1) })
        }
        if unitGroupPrice > 0 {
            return POSMoney.round(unitGroupPrice * Double(quantity))
        }
        return POSMoney.round(accessory.pos_canonicalUnitPrice * Double(quantity))
    }

    /// `unitPrices` is an untyped `[[String: Any]]` because it crosses the
    /// Objective-C callable boundary, where a price can arrive as `NSNumber`,
    /// `Int`, or `Double`. `as? Double` alone silently reads those as 0, which
    /// would under-total a live-pet line, so every numeric representation is
    /// accepted explicitly.
    static func unitPrice(from entry: [String: Any]) -> Double {
        guard let raw = entry["unitPrice"] else { return 0 }
        if let value = raw as? Double { return value.isFinite ? value : 0 }
        if let value = raw as? NSNumber {
            let value = value.doubleValue
            return value.isFinite ? value : 0
        }
        if let value = raw as? Int { return Double(value) }
        if let value = raw as? String, let parsed = Double(value), parsed.isFinite { return parsed }
        return 0
    }

    @MainActor
    var unitPriceDisplay: Double {
        if isIndividuallyTracked {
            return quantity > 0 ? POSMoney.round(lineTotal / Double(quantity)) : 0
        }
        if unitGroupPrice > 0 {
            return unitGroupPrice
        }
        return accessory.pos_canonicalUnitPrice
    }

    // Lot & Expiry Tracking V2
    var lotId: String? = nil
    var lotNumber: String? = nil
    var lotExpiryDate: Date? = nil

    var effectiveExpiryDate: Date? {
        lotExpiryDate ?? accessory.expiryDate
    }

    var isExpired: Bool {
        guard let exp = effectiveExpiryDate else { return false }
        return exp <= Date()
    }

    var isNearExpiry: Bool {
        guard let exp = effectiveExpiryDate, !isExpired else { return false }
        let days = Calendar.current.dateComponents([.day], from: Date(), to: exp).day ?? 0
        return days <= 30
    }

    var expiryDisplayText: String? {
        guard let exp = effectiveExpiryDate else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: exp)
    }

    static func == (lhs: POSCartItem, rhs: POSCartItem) -> Bool {
        lhs.id == rhs.id
            && lhs.quantity == rhs.quantity
            && lhs.unitIDs == rhs.unitIDs
            && lhs.quantityGroupID == rhs.quantityGroupID
            && lhs.salesChannel == rhs.salesChannel
            && lhs.lotId == rhs.lotId
    }
}

// MARK: - POS Discount Models

enum POSDiscountType: String, CaseIterable, Identifiable {
    case percentage = "percentage"
    case fixedAmount = "fixed"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .percentage:
            return Language.get("POS_Discount_Percentage", alter: "نسبة مئوية (%)")
        case .fixedAmount:
            return Language.get("POS_Discount_FixedAmount", alter: "مبلغ ثابت (ر.ق)")
        }
    }
}

struct POSDiscount: Equatable {
    var type: POSDiscountType
    var value: Double // e.g. 10 for 10%, or 25 for 25 QAR

    func calculateAmount(subtotal: Double) -> Double {
        guard subtotal > 0 && value > 0 else { return 0 }
        switch type {
        case .percentage:
            let pct = min(max(value, 0), 100)
            return POSMoney.round(subtotal * pct / 100.0)
        case .fixedAmount:
            return min(POSMoney.round(subtotal), POSMoney.round(max(value, 0)))
        }
    }

    func displayBadge(subtotal: Double) -> String {
        switch type {
        case .percentage:
            let amt = calculateAmount(subtotal: subtotal)
            let formattedAmt = String(format: "%.2f", amt)
            return "-\(formattedAmt) (\(posSafeInt(value))%)"
        case .fixedAmount:
            return "-\(String(format: "%.2f", value)) ر.ق"
        }
    }

    var isPercentage: Bool {
        type == .percentage
    }

    func displayLabel(subtotal: Double) -> String {
        displayBadge(subtotal: subtotal)
    }
}

// MARK: - Exact Animal Picker State

/// Sendable projection of `PPPOSInventoryUnit` so callable results can cross
/// into the main actor without sending a non-Sendable ObjC object.
struct POSAnimalUnit: Identifiable, Hashable, Sendable {
    let unitID: String
    let ringTag: String
    let sellingPrice: Double
    let currentBranchId: String
    var fallbackBranchId: String = ""
    var imageURL: String = ""
    var mediaURLs: [String] = []
    var subSubKindID: Int = 0
    var subSubKindNameAr: String = ""
    var subSubKindNameEn: String = ""
    var subSubKindItemID: Int = 0
    var subSubKindItemNameAr: String = ""
    var subSubKindItemNameEn: String = ""

    var subSubKindName: String {
        if Language.isRTL() {
            return !subSubKindNameAr.isEmpty ? subSubKindNameAr : subSubKindNameEn
        } else {
            return !subSubKindNameEn.isEmpty ? subSubKindNameEn : subSubKindNameAr
        }
    }

    var subSubKindItemName: String {
        if Language.isRTL() {
            return !subSubKindItemNameAr.isEmpty ? subSubKindItemNameAr : subSubKindItemNameEn
        } else {
            return !subSubKindItemNameEn.isEmpty ? subSubKindItemNameEn : subSubKindItemNameAr
        }
    }

    var id: String { unitID }
    var label: String { ringTag.isEmpty ? unitID : ringTag }
    @MainActor
    func isSelectable(in activeBranch: String?, activeBranchIsDefault: Bool = BranchContextStore.shared.activeBranch?.isDefault ?? false) -> Bool {
        PPBranchInventoryResolver.isLivePetUnitInBranch(
            unitBranchID: currentBranchId,
            fallbackBranchID: fallbackBranchId,
            activeBranchID: activeBranch,
            activeBranchIsDefault: activeBranchIsDefault,
            sellingPrice: sellingPrice
        )
    }

    @MainActor
    var isSelectable: Bool {
        isSelectable(
            in: BranchContextStore.shared.activeBranch?.branchID,
            activeBranchIsDefault: BranchContextStore.shared.activeBranch?.isDefault ?? false
        )
    }
}

/// Sendable projection of an Objective-C/Firebase failure. The callable
/// callback can arrive off the main actor, so Foundation objects must not be
/// captured by the `@MainActor` task that updates SwiftUI state.
private struct POSSubmitFailure: Sendable {
    let productID: String
    let productName: String
    let unitID: String
    let ringTag: String
    let domainCode: String
    let creditApprovalRequestJSON: Data?
    let functionsCode: Int
    let serverMessage: String
    let submittedPrice: Double?
    let authoritativePrice: Double?
    let errorDomain: String

    init(error: Error) {
        let nsError = error as NSError
        errorDomain = nsError.domain
        var details = PPPOSService.exactUnitConflictDetails(forError: error)
        if details.isEmpty {
            if let dict = (nsError.userInfo["details"] as? [String: Any]) ??
                          (nsError.userInfo["FIRFunctionsErrorDetailsKey"] as? [String: Any]) {
                details = dict
            }
        }
        productID = (details["productId"] as? String) ?? ""
        productName = (details["productName"] as? String) ?? ""
        unitID = (details["unitId"] as? String) ?? ""
        ringTag = (details["ringTag"] as? String) ?? ""
        var extractedDomain = ((details["domainCode"] as? String) ?? (details["code"] as? String) ?? "").uppercased()
        if extractedDomain.isEmpty {
            let desc = nsError.localizedDescription.uppercased()
            if desc.contains("POS_CREDIT_POLICY_REQUIRED") || desc.contains("CREDIT POLICY MUST BE APPROVED") || desc.contains("سياسة") {
                extractedDomain = "POS_CREDIT_POLICY_REQUIRED"
            } else if desc.contains("POS_CREDIT_DISABLED") || desc.contains("CREDIT ISSUANCE IS NOT CONFIGURED") {
                extractedDomain = "POS_CREDIT_DISABLED"
            } else if desc.contains("POS_CREDIT_CUSTOMER_REQUIRED") || desc.contains("CANONICAL POS CUSTOMER IS REQUIRED") {
                extractedDomain = "POS_CREDIT_CUSTOMER_REQUIRED"
            } else if desc.contains("POS_CREDIT_INELIGIBLE") || desc.contains("IS NOT ACTIVE") {
                extractedDomain = "POS_CREDIT_INELIGIBLE"
            } else if desc.contains("POS_CREDIT_APPROVAL_REQUIRED") {
                extractedDomain = "POS_CREDIT_APPROVAL_REQUIRED"
            } else if desc.contains("POS_CREDIT_VERSION_CONFLICT") {
                extractedDomain = "POS_CREDIT_VERSION_CONFLICT"
            } else if desc.contains("POS_CREDIT_RECONCILIATION_REQUIRED") {
                extractedDomain = "POS_CREDIT_RECONCILIATION_REQUIRED"
            }
        }
        domainCode = extractedDomain
        creditApprovalRequestJSON = (details["approvalRequest"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) }
        functionsCode = nsError.code
        serverMessage = nsError.localizedDescription
        if let sub = details["submittedPrice"] as? NSNumber {
            submittedPrice = sub.doubleValue
        } else if let sub = details["submittedPrice"] as? Double {
            submittedPrice = sub
        } else {
            submittedPrice = nil
        }
        if let auth = details["authoritativePrice"] as? NSNumber {
            authoritativePrice = auth.doubleValue
        } else if let auth = details["authoritativePrice"] as? Double {
            authoritativePrice = auth
        } else {
            authoritativePrice = nil
        }
        let domainStr = nsError.domain as String
        isFunctionsError = domainStr == FunctionsErrorDomain ||
                           domainStr == "com.firebase.functions" ||
                           domainStr == "FIRFunctionsErrorDomain" ||
                           domainStr.contains("Functions")
    }

    /// `functionsCode` is only meaningful for a Cloud Functions error. Without
    /// this the service's own codes (400/502) or a URL-loading code could be
    /// read as `permission-denied`/`unauthenticated` and show the operator a
    /// misleading recovery instruction.
    let isFunctionsError: Bool

    /// Connection, reachability, or service unavailability where the request could not reach or was rejected by transport.
    var isNetworkError: Bool {
        if isFunctionsError && functionsCode == 14 {
            return true
        }
        if errorDomain == NSURLErrorDomain {
            switch functionsCode {
            case NSURLErrorNotConnectedToInternet,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorNetworkConnectionLost,
                 NSURLErrorDNSLookupFailed,
                 NSURLErrorCannotFindHost,
                 NSURLErrorDataNotAllowed,
                 NSURLErrorInternationalRoamingOff,
                 NSURLErrorCallIsActive:
                return true
            default:
                break
            }
        }
        let lower = serverMessage.lowercased()
        return lower.contains("offline") ||
               lower.contains("internet connection appears to be offline") ||
               lower.contains("network connection was lost") ||
               lower.contains("could not connect to the server") ||
               lower.contains("service is currently unavailable")
    }

    /// The server rejected the command outright, so no transaction exists and
    /// nothing needs reconciling. Anything else — transport failure, timeout,
    /// internal error — leaves the outcome genuinely unknown.
    var isDefinitiveRejection: Bool {
        if !domainCode.isEmpty { return true }
        if isNetworkError { return true }
        guard isFunctionsError else {
            let c = functionsCode
            return c == 400 || c == 403 || c == 404 || c == 409 || c == 422
        }
        switch functionsCode {
        // invalid-argument (3), not-found (5), already-exists (6),
        // permission-denied (7), failed-precondition (9), aborted (10),
        // out-of-range (11), unavailable (14), unauthenticated (16).
        case 3, 5, 6, 7, 9, 10, 11, 14, 16:
            return true
        default:
            return false
        }
    }

    /// Only a unit-level conflict justifies dropping the operator's selected
    /// animals. A stock shortfall or permission error is retryable, and
    /// deleting cart lines for those loses work the operator must redo.
    var isExactUnitConflict: Bool {
        switch domainCode {
        case "POS_INVENTORY_UNIT_NOT_FOUND",
             "POS_INVENTORY_UNIT_UNAVAILABLE",
             "POS_INVENTORY_UNIT_BRANCH_MISMATCH",
             "INVENTORY_UNIT_BRANCH_MISMATCH":
            return true
        default:
            return false
        }
    }

    /// Infra `already-exists`: this command key is bound to a different sale
    /// payload, so it can never succeed again and must be released.
    var isCommandKeyConflict: Bool {
        isFunctionsError && functionsCode == 6
    }
}

/// Durable record of a dispatched POS command whose outcome was never observed.
///
/// The server keys idempotency on `(actorUid, commandId)` with no expiry, so a
/// command ID is only safe to reuse while the client still has it. It lived in
/// memory only, which meant a crash or force-quit mid-checkout lost the key —
/// the operator's natural retry then minted a new command and the customer was
/// charged, and stock deducted, twice. Persisting the key lets the next launch
/// warn instead of silently duplicating.
private enum POSPendingCommandStore {
    private static let commandKey = "PPAdmin.POS.PendingCommand.v1.commandId"
    private static let totalKey = "PPAdmin.POS.PendingCommand.v1.total"
    private static let itemCountKey = "PPAdmin.POS.PendingCommand.v1.itemCount"
    private static let dispatchedAtKey = "PPAdmin.POS.PendingCommand.v1.dispatchedAt"

    struct Record {
        let commandID: String
        let total: Double
        let itemCount: Int
        let dispatchedAt: Date
    }

    static func record(commandID: String, total: Double, itemCount: Int) {
        let defaults = UserDefaults.standard
        defaults.set(commandID, forKey: commandKey)
        defaults.set(total, forKey: totalKey)
        defaults.set(itemCount, forKey: itemCountKey)
        defaults.set(Date().timeIntervalSince1970, forKey: dispatchedAtKey)
    }

    static func clear() {
        let defaults = UserDefaults.standard
        [commandKey, totalKey, itemCountKey, dispatchedAtKey].forEach { defaults.removeObject(forKey: $0) }
    }

    static func pending() -> Record? {
        let defaults = UserDefaults.standard
        guard let commandID = defaults.string(forKey: commandKey), !commandID.isEmpty else { return nil }
        return Record(
            commandID: commandID,
            total: defaults.double(forKey: totalKey),
            itemCount: defaults.integer(forKey: itemCountKey),
            dispatchedAt: Date(timeIntervalSince1970: defaults.double(forKey: dispatchedAtKey))
        )
    }
}

public struct POSPriceDiscrepancyItem: Identifiable, Sendable {
    public var id: String { productID }
    public let productID: String
    public let productName: String
    public let submittedPrice: Double
    public let authoritativePrice: Double
}

@MainActor
final class POSUnitPickerState: ObservableObject {
    @Published var product: PetAccessory?
    @Published var units: [POSAnimalUnit] = []
    @Published var selectedUnitIDs: [String] = []
    @Published var isLoading = false
    @Published var isLoadingMore = false
    @Published var errorMessage: String?
    @Published var hasMore = false

    var nextCursor: String?
    private var requestID = 0

    var isPresented: Bool { product != nil }

    func selectableUnits() -> [POSAnimalUnit] {
        units.filter { $0.isSelectable }
    }

    func open(product: PetAccessory, preselected: [String]) {
        requestID += 1
        self.product = product
        units = []
        selectedUnitIDs = preselected
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        hasMore = false
        nextCursor = nil
        load(reset: true, preselected: preselected)
    }

    func close() {
        requestID += 1
        product = nil
        units = []
        selectedUnitIDs = []
        isLoading = false
        isLoadingMore = false
        errorMessage = nil
        hasMore = false
        nextCursor = nil
    }

    var selectedSubtotal: Double {
        let selectedSet = Set(selectedUnitIDs)
        return units.filter { selectedSet.contains($0.unitID) && $0.isSelectable }
            .reduce(0) { $0 + $1.sellingPrice }
    }

    var allSelectableSelected: Bool {
        let selectable = selectableUnits()
        guard !selectable.isEmpty else { return false }
        let selectedSet = Set(selectedUnitIDs)
        return selectable.allSatisfy { selectedSet.contains($0.unitID) }
    }

    func toggleSelectAll() {
        let selectable = selectableUnits()
        if allSelectableSelected {
            selectedUnitIDs.removeAll()
        } else {
            selectedUnitIDs = selectable.map { $0.unitID }
        }
        errorMessage = nil
    }

    func toggle(_ unitID: String) {
        if let index = selectedUnitIDs.firstIndex(of: unitID) {
            selectedUnitIDs.remove(at: index)
        } else {
            selectedUnitIDs.append(unitID)
        }
        errorMessage = nil
    }

    func loadMore() {
        guard hasMore, !isLoading, !isLoadingMore, nextCursor != nil else { return }
        isLoadingMore = true
        load(reset: false, preselected: selectedUnitIDs)
    }

    private func load(reset: Bool, preselected: [String]) {
        guard let productID = product?.accessoryID else { return }
        let token = requestID
        let cursor = reset ? nil : nextCursor
        let fallbackBranch = (product?.storeID ?? product?.branchID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        PPPOSService.shared().listAvailableUnits(forProductID: productID, cursor: cursor) { [weak self] units, nextCursor, hasMore, error in
            // Project to Sendable values before crossing to the main actor.
            let unitsList = units ?? []
            let projected: [POSAnimalUnit] = unitsList.map { unit in
                POSAnimalUnit(
                    unitID: unit.unitID ?? "",
                    ringTag: unit.ringTag ?? "",
                    sellingPrice: unit.sellingPrice,
                    currentBranchId: unit.currentBranchId ?? "",
                    fallbackBranchId: fallbackBranch,
                    imageURL: unit.imageURL ?? "",
                    mediaURLs: unit.mediaURLs ?? [],
                    subSubKindID: unit.subSubKindID?.intValue ?? 0,
                    subSubKindNameAr: unit.subSubKindNameAr ?? "",
                    subSubKindNameEn: unit.subSubKindNameEn ?? "",
                    subSubKindItemID: unit.subSubKindItemID?.intValue ?? 0,
                    subSubKindItemNameAr: unit.subSubKindItemNameAr ?? "",
                    subSubKindItemNameEn: unit.subSubKindItemNameEn ?? ""
                )
            }
            let cursorValue = nextCursor
            let hasMoreValue = hasMore
            let failed = error != nil

            Task { @MainActor in
                guard let self, self.requestID == token else { return }
                self.isLoading = false
                self.isLoadingMore = false

                if failed {
                    self.errorMessage = Language.get("POS_ExactUnitLoadFailed", alter: "تعذر تحميل سجلات الحيوانات المتاحة.")
                    self.hasMore = false
                    return
                }

                var merged = reset ? [] : self.units
                var seen = Set(merged.map { $0.unitID })
                for unit in projected where !seen.contains(unit.unitID) {
                    merged.append(unit)
                    seen.insert(unit.unitID)
                }
                self.units = merged.sorted {
                    $0.label.localizedStandardCompare($1.label) == .orderedAscending
                }
                self.nextCursor = cursorValue
                self.hasMore = hasMoreValue && !(cursorValue ?? "").isEmpty

                // Console parity: preselections that are gone must be dropped.
                let available = Set(self.selectableUnits().map { $0.unitID })
                if !self.hasMore {
                    let kept = self.selectedUnitIDs.filter { available.contains($0) }
                    if kept.count != self.selectedUnitIDs.count {
                        self.errorMessage = Language.get("POS_ExactAnimalChanged", alter: "تغيرت سجلات الحيوانات المتاحة. راجع الاختيار المحدد قبل الدفع.")
                    }
                    self.selectedUnitIDs = kept
                } else if reset {
                    self.selectedUnitIDs = preselected.filter { available.contains($0) }
                }
            }
        }
    }
}

// MARK: - POS Color Variant Picker State

@MainActor
final class POSVariantPickerState: ObservableObject {
    @Published var familyId: String?
    @Published var members: [PetAccessory] = []
    @Published var primaryAccessory: PetAccessory?
    @Published var focusedAccessoryID: String?
    @Published private(set) var scannedAccessoryID: String?
    @Published private(set) var scannedQuantityGroupID: String?

    var isPresented: Bool { familyId != nil && !members.isEmpty }

    var dimension: PPAccessoryVariantDimensionType {
        PetAccessory.detectFamilyDimension(members: members)
    }

    var navigationTitle: String {
        dimension.selectionTitle
    }

    var dimensionCountLabel: String {
        dimension.countOptionsLabel
    }

    func open(familyId: String, members: [PetAccessory], primary: PetAccessory?, focusedAccessoryID: String? = nil,
              isScannedMatch: Bool = false, scannedQuantityGroupID: String? = nil) {
        self.familyId = familyId
        self.members = members.sorted { lhs, rhs in
            lhs.variantSortOrder == rhs.variantSortOrder
                ? lhs.accessoryID < rhs.accessoryID
                : lhs.variantSortOrder < rhs.variantSortOrder
        }
        self.primaryAccessory = primary ?? members.first(where: { $0.isDefaultVariant }) ?? members.first
        self.focusedAccessoryID = focusedAccessoryID ?? primary?.accessoryID
        self.scannedAccessoryID = isScannedMatch ? self.focusedAccessoryID : nil
        self.scannedQuantityGroupID = isScannedMatch ? scannedQuantityGroupID : nil
    }

    func close() {
        familyId = nil
        members = []
        primaryAccessory = nil
        focusedAccessoryID = nil
        scannedAccessoryID = nil
        scannedQuantityGroupID = nil
    }
}

// MARK: - POS Sell Unit Picker State

private enum POSVariantPickerHandoff {
    case sellUnit(PetAccessory, String?)
    case exactAnimal(PetAccessory)
}

@MainActor
final class POSSellUnitPickerState: ObservableObject {
    @Published var isPresented: Bool = false
    @Published var product: PetAccessory? = nil
    @Published var selectedGroup: POSQuantityGroupInfo? = nil
    @Published var quantity: Int = 1
    @Published var cartItemID: UUID? = nil
    @Published var errorMessage: String? = nil

    var isEditingCartItem: Bool { cartItemID != nil }

    func open(
        product: PetAccessory,
        selectedGroupID: String? = nil,
        cartItem: POSCartItem? = nil,
        channel: POSSalesChannel
    ) {
        self.product = product
        self.cartItemID = cartItem?.id
        self.errorMessage = nil
        let eligible = product.pos_eligibleQuantityGroups(for: channel)
        if let targetID = selectedGroupID ?? cartItem?.quantityGroupID,
           let matched = eligible.first(where: { $0.id == targetID }) {
            self.selectedGroup = matched
        } else {
            let defGroup = (channel == .wholesale)
                ? product.pos_defaultWholesaleGroup()
                : product.pos_defaultRetailGroup()
            self.selectedGroup = defGroup ?? eligible.first
        }
        self.quantity = max(1, cartItem?.quantity ?? 1)
        self.isPresented = true
    }

    func close() {
        isPresented = false
        product = nil
        selectedGroup = nil
        quantity = 1
        cartItemID = nil
        errorMessage = nil
    }
}

// MARK: - POS FastSell ViewModel

@MainActor
final class POSFastSellViewModel: ObservableObject {
    @Published var searchText: String = ""
    @Published private(set) var allAccessories: [PetAccessory] = []
    @Published private(set) var cartItems: [POSCartItem] = []
    private var branchInventoryCancellable: AnyCancellable?
    private var branchProjectionStatusCancellables = Set<AnyCancellable>()
    private var branchChangeCancellable: AnyCancellable?
    private var creditAuthorizationCancellable: AnyCancellable?
    private var creditBalanceCancellable: AnyCancellable?
    private var lastObservedBranchID: String? = PPBranchInventoryResolver.canonicalBranchID(BranchContextStore.shared.activeBranch?.branchID)

    init() {
        branchInventoryCancellable = PPBranchInventoryService.shared.$inventoryMap
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }

        PPBranchInventoryService.shared.$currentBranchId
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &branchProjectionStatusCancellables)

        PPBranchInventoryService.shared.$settingsMap
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &branchProjectionStatusCancellables)

        PPBranchInventoryService.shared.$isServerConfirmed
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &branchProjectionStatusCancellables)

        branchChangeCancellable = BranchContextStore.shared.$activeBranch
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newBranch in
                guard let self = self else { return }
                let nextBranchID = PPBranchInventoryResolver.canonicalBranchID(newBranch?.branchID)
                // Reloading the same branch must never discard a sale. A real
                // change invalidates all branch-specific draft data together.
                if self.lastObservedBranchID != nextBranchID {
                    if self.lastObservedBranchID != nil { self.resetBranchDraft() }
                    self.lastObservedBranchID = nextBranchID
                    self.invalidateSubmissionCommand()
                }
                self.invalidateCreditContext()
                self.hideCreditReceiptOnSessionChange()
                self.objectWillChange.send()
            }

        // The session root owns the staff listener. Re-evaluate its canonical
        // projection when grants change, without opening another subscription.
        creditAuthorizationCancellable = NotificationCenter.default.publisher(
            for: Notification.Name("PPAdminCommandAuthorizationDidChangeNotification")
        )
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.invalidateCreditContext()
                self.hideCreditReceiptOnSessionChange()
                self.objectWillChange.send()
            }
        creditBalanceCancellable = NotificationCenter.default.publisher(for: Notification.Name("PPAccountingDataDidChangeNotification"))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self else { return }
                if let branchID = notification.userInfo?["branchId"] as? String,
                   branchID != BranchContextStore.shared.activeBranch?.branchID { return }
                if let customerID = notification.userInfo?["customerId"] as? String,
                   customerID != self.selectedCustomer?.id { return }
                self.invalidateCreditContext()
                if self.showsCreditCheckout && !self.isSubmitting && self.creditRecovery == nil {
                    self.loadCreditContext()
                }
            }
    }
    @Published private(set) var selectedPaymentMethod: String = "cash"
    @Published var attachedCheque: PPScannedCheque? = nil
    @Published private(set) var isSubmitting = false
    @Published private(set) var isPreparingReceipt = false
    @Published var submitError: String?
    @Published private(set) var completedReceipt: POSCompletedReceipt?
    @Published private(set) var receiptNotice: String?
    @Published var showsCreditCheckout = false
    @Published private(set) var creditContext: POSCreditContext?
    @Published private(set) var isLoadingCreditContext = false
    @Published private(set) var creditError: String?
    @Published private(set) var creditRecovery: POSCreditPendingStore.Record?
    @Published private(set) var creditRecoveryError: String?
    private var creditContextRequestID = UUID()
    private var creditContextActorUID: String?
    private var creditReceiptReady: POSCompletedReceipt?
    // Matches AdminSessionStore's Firebase listener lifetime convention.
    private nonisolated(unsafe) var creditAuthListener: AuthStateDidChangeListenerHandle?

    deinit {
        if let creditAuthListener { Auth.auth().removeStateDidChangeListener(creditAuthListener) }
    }

    /// Filter, search, and live catalog presentation states.
    @Published var catalogFilter: POSCatalogFilter = .all
    @Published var catalogSearchText: String = ""
    @Published private(set) var recentSearchQueries: [String] = []
    @Published private(set) var isCatalogLoading = true
    @Published private(set) var catalogErrorMessage: String?
    private var searchIndexByID: [String: POSCatalogSearchIndexEntry] = [:]

    @Published var selectedCustomer: POSCustomerRecord? = nil {
        didSet { invalidateCreditContext() }
    }
    @Published var appliedDiscount: POSDiscount? = nil
    @Published var deliveryFee: Double = 0.0

    // Commercial Channel & Wholesale Reconciliation
    @Published var salesChannel: POSSalesChannel = .retail
    @Published var showWholesaleReconciliationAlert: Bool = false
    @Published var unsupportedWholesaleCartItems: [POSCartItem] = []

    // Apple-Grade Price Discrepancy Reconciliation
    @Published var priceDiscrepancy: POSPriceDiscrepancyItem? = nil

    /// Set when a sale was dispatched but its outcome was never observed —
    /// typically because the app was terminated mid-checkout. Warning the
    /// operator to reconcile against POS history is the only way to stop the
    /// sale being rung a second time on the next shift.
    @Published var unconfirmedSaleNotice: String? = nil

    func reconcilePrice(productID: String, newPrice: Double) {
        guard let idx = cartIndex(for: productID) else {
            priceDiscrepancy = nil
            return
        }
        var item = cartItems.remove(at: idx)
        item.unitGroupPrice = newPrice
        item.unitGroupPriceMinor = POSMoney.minorUnits(newPrice)
        cartItems.insert(item, at: idx)
        priceDiscrepancy = nil
        invalidateSubmissionCommand()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    func dismissPriceDiscrepancy() {
        priceDiscrepancy = nil
    }

    var canSellWholesale: Bool {
        guard let currentUID = Auth.auth().currentUser?.uid,
              let staff = PPStaffAuth.shared().cachedCurrentStaff,
              staff.uid == currentUID, staff.isActive() else { return false }

        // Infra grants inherited legacy authority only to the canonical root
        // role. Enforced projections and ordinary staff need the explicit
        // wholesale permission; retail selling authority never implies it.
        let mode = staff.authorizationMode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "legacy"
        guard ["legacy", "shadow", "prepared", "enforced"].contains(mode) else { return false }
        if staff.role == .superAdmin, mode != "enforced" { return true }
        return staff.explicitPermissions.contains("pos.sell") &&
            staff.explicitPermissions.contains("pos.sell.wholesale")
    }

    /// `true` only when the canonical `staff_users` record is loaded and
    /// positively lacks `pos.sell`.
    ///
    /// The server authorizes every `processTransaction` call, so this is not a
    /// security boundary — it exists so a `pos.view`-only operator is told
    /// before ringing up a full cart instead of after. It is deliberately
    /// fail-open on a cold cache: refusing checkout because the staff snapshot
    /// has not loaded yet would lock out a permitted cashier, which is worse
    /// than deferring to the server's denial.
    var isSaleExplicitlyDenied: Bool {
        if let currentUid = Auth.auth().currentUser?.uid, currentUid == "PUIDPOFFICILAL20262214" {
            return false
        }
        if let currentUser = UserManager.shared().currentUser, currentUser.isSuperAdmin || currentUser.isAdmin {
            return false
        }
        guard let staff = PPStaffAuth.shared().cachedCurrentStaff else { return false }
        if staff.uid == "PUIDPOFFICILAL20262214" || staff.role == .superAdmin || staff.role == .owner || staff.isAdmin() || PPStaffAuth.isAdminRole(staff.role) {
            return false
        }
        return !staff.hasPermission("pos.sell")
    }

    func requestSalesChannelChange(_ newChannel: POSSalesChannel) {
        guard newChannel != salesChannel else { return }
        if newChannel == .wholesale {
            guard canSellWholesale else {
                submitError = Language.get("POS_Wholesale_Permission_Required", alter: "صلاحية البيع بالجملة غير متوفرة لهذا المستخدم.")
                return
            }
            let unsupported = cartItems.filter { !$0.accessory.pos_supportsWholesale }
            if !unsupported.isEmpty {
                unsupportedWholesaleCartItems = unsupported
                showWholesaleReconciliationAlert = true
                return
            }
            confirmSwitchToWholesale(removeUnavailable: false)
        } else {
            salesChannel = .retail
            repriceCartForRetail()
            invalidateSubmissionCommand()
        }
    }

    func confirmSwitchToWholesale(removeUnavailable: Bool) {
        if removeUnavailable {
            let unsupportedIDs = Set(unsupportedWholesaleCartItems.map { $0.id })
            cartItems.removeAll { unsupportedIDs.contains($0.id) }
        }
        unsupportedWholesaleCartItems = []
        showWholesaleReconciliationAlert = false
        salesChannel = .wholesale
        repriceCartForWholesale()
        invalidateSubmissionCommand()
    }

    private func repriceCartForWholesale() {
        for i in 0..<cartItems.count {
            guard !cartItems[i].isIndividuallyTracked else { continue }
            cartItems[i].salesChannel = "wholesale"
            if let wGroup = cartItems[i].accessory.pos_defaultWholesaleGroup() {
                cartItems[i].quantityGroupID = wGroup.id
                cartItems[i].quantityGroupNameAr = wGroup.nameAr
                cartItems[i].quantityGroupNameEn = wGroup.nameEn
                cartItems[i].unitsPerGroup = max(1, wGroup.unitsPerGroup)
                cartItems[i].unitGroupPrice = wGroup.wholesalePrice
                cartItems[i].unitGroupPriceMinor = wGroup.wholesalePriceMinor ?? POSMoney.minorUnits(wGroup.wholesalePrice)
            }
        }
    }

    private func repriceCartForRetail() {
        for i in 0..<cartItems.count {
            guard !cartItems[i].isIndividuallyTracked else { continue }
            cartItems[i].salesChannel = "retail"
            let rGroup = cartItems[i].accessory.pos_defaultRetailGroup()
            cartItems[i].quantityGroupID = rGroup.id
            cartItems[i].quantityGroupNameAr = rGroup.nameAr
            cartItems[i].quantityGroupNameEn = rGroup.nameEn
            cartItems[i].unitsPerGroup = max(1, rGroup.unitsPerGroup)
            let retailPrice = rGroup.retailPrice > 0 ? rGroup.retailPrice : cartItems[i].accessory.pos_canonicalUnitPrice
            cartItems[i].unitGroupPrice = retailPrice
            cartItems[i].unitGroupPriceMinor = rGroup.retailPriceMinor ?? POSMoney.minorUnits(retailPrice)
        }
    }

    var wholesaleUnavailableAlertMessage: String {
        let count = unsupportedWholesaleCartItems.count
        let names = unsupportedWholesaleCartItems.map { $0.accessory.name }.prefix(3).joined(separator: "، ")
        return String(
            format: Language.get("POS_Wholesale_Unavailable_Message_Format", alter: "البيع بالجملة غير متاح لـ %d من أصناف السلة:\n%@"),
            count,
            names
        )
    }

    func setQuantityGroup(for itemID: UUID, groupID: String, nameAr: String, nameEn: String, unitsPerGroup: Int, price: Double, priceMinor: Int) {
        guard let idx = cartItems.firstIndex(where: { $0.id == itemID }) else { return }
        cartItems[idx].quantityGroupID = groupID
        cartItems[idx].quantityGroupNameAr = nameAr
        cartItems[idx].quantityGroupNameEn = nameEn
        cartItems[idx].unitsPerGroup = unitsPerGroup
        cartItems[idx].unitGroupPrice = price
        cartItems[idx].unitGroupPriceMinor = priceMinor
        invalidateSubmissionCommand()
    }

    func count(for filter: POSCatalogFilter) -> Int {
        allAccessories.filter { $0.pos_isSellable && filter.matches($0) }.count
    }

    func clearSelectedCustomer() {
        if let prev = selectedCustomer {
            POSLogger.info("customer.cleared", category: "customer", message: "Cleared selected customer '\(prev.name)'")
        }
        selectedCustomer = nil
        invalidateSubmissionCommand()
    }

    func applyDiscount(_ discount: POSDiscount?) {
        appliedDiscount = discount
        if let d = discount {
            POSLogger.info("discount.applied", category: "pricing", message: "Applied discount: \(d.displayLabel(subtotal: cartSubtotal)) (Amount: \(discountAmount) QAR, Final Total: \(cartTotal) QAR)", metadata: [
                "isPercent": d.isPercentage,
                "value": d.value,
                "deduction": discountAmount,
                "cartTotal": cartTotal
            ])
        } else {
            POSLogger.info("discount.cleared", category: "pricing", message: "Discount cleared from cart")
        }
        invalidateSubmissionCommand()
    }

    func clearDiscount() {
        guard appliedDiscount != nil else { return }
        appliedDiscount = nil
        POSLogger.info("discount.cleared", category: "pricing", message: "Discount cleared from cart (Total: \(cartTotal) QAR)")
        invalidateSubmissionCommand()
    }

    func setDeliveryFee(_ fee: Double) {
        let rounded = max(0, POSMoney.round(fee))
        guard !POSMoney.matches(deliveryFee, rounded) else { return }
        deliveryFee = rounded
        POSLogger.info("delivery_fee.applied", category: "pricing", message: "Set delivery fee: \(rounded) QAR (Final Total: \(cartTotal) QAR)", metadata: [
            "fee": rounded,
            "cartTotal": cartTotal
        ])
        invalidateSubmissionCommand()
    }

    func clearDeliveryFee() {
        guard deliveryFee > 0 else { return }
        deliveryFee = 0.0
        POSLogger.info("delivery_fee.cleared", category: "pricing", message: "Delivery fee cleared from cart (Total: \(cartTotal) QAR)")
        invalidateSubmissionCommand()
    }

    /// Owns the catalog snapshot registration.
    ///
    /// `PPFirestoreListenerToken` removes the registration from its own
    /// `deinit`, so the listener is released even when the view is destroyed
    /// without `onDisappear` running. A `deinit` on this `@MainActor` model
    /// could not do that itself — Swift 6 forbids touching a non-`Sendable`
    /// `ListenerRegistration` from a nonisolated `deinit`.
    private var listener: PPFirestoreListenerToken?
    /// Staleness token for the catalog snapshot listener, mirroring
    /// `POSUnitPickerState.requestID`.
    private var catalogListenerGeneration = UUID()
    /// Retained across an uncertain callable response so retrying the same
    /// checkout cannot create a second transaction. Any cart/payment change
    /// invalidates it and starts a new command.
    private var submissionCommandID: String?
    private var submissionCashReceived: Double?
    private var receiptRequestID: UUID?

    /// Identifies the submission currently awaiting a response.
    ///
    /// This is deliberately **not** `submissionCommandID`. That ID is a retry
    /// key that every cart, discount, customer and payment mutation
    /// invalidates on purpose, so gating the completion handler on it meant a
    /// single edit during flight discarded the server's answer entirely:
    /// `isSubmitting` stayed `true` forever behind the blocking overlay while a
    /// sale that may already have been committed produced no receipt, no
    /// change due and no error. This token is owned only by `submitOrder` and
    /// its completion, so an outcome is always applied exactly once.
    private var inFlightSubmissionToken: UUID?

    /// The cart exactly as submitted, held on the main actor.
    ///
    /// `POSCartItem` is not `Sendable` — it carries the `PetAccessory` ObjC
    /// object and an untyped `[[String: Any]]` — so it must not be captured by
    /// the callable's `@Sendable` completion closure. Parking the snapshot here
    /// and reading it back inside the `@MainActor` hop keeps the receipt built
    /// from what was actually sold without crossing an isolation boundary.
    private var submittedCartSnapshot: [POSCartItem] = []

    private func searchIndexEntry(for item: PetAccessory) -> POSCatalogSearchIndexEntry {
        if let cached = searchIndexByID[item.accessoryID] {
            return cached
        }
        let built = POSCatalogSearchEngine.makeIndexEntry(for: item)
        searchIndexByID[item.accessoryID] = built
        return built
    }

    private func searchScore(for item: PetAccessory, normQuery: String, tokens: [String]) -> Int {
        guard !normQuery.isEmpty else { return 0 }
        let entry = searchIndexEntry(for: item)
        return POSCatalogSearchEngine.matchScore(
            entry: entry,
            isDefaultVariant: item.isDefaultVariant,
            normQuery: normQuery,
            tokens: tokens
        )
    }

    func recordSearchHistory(_ rawQuery: String) {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = POSFastSellViewNormalization.normalize(trimmed)
        guard trimmed.count >= 2, !normalized.isEmpty else { return }

        recentSearchQueries.removeAll {
            POSFastSellViewNormalization.normalize($0) == normalized
        }
        recentSearchQueries.insert(trimmed, at: 0)
        if recentSearchQueries.count > 6 {
            recentSearchQueries = Array(recentSearchQueries.prefix(6))
        }
    }

    func clearSearchHistory() {
        recentSearchQueries.removeAll()
    }

    var searchResults: [PetAccessory] {
        let normQ = POSFastSellViewNormalization.normalize(searchText)
        guard !normQ.isEmpty else { return allAccessories }
        let tokens = POSFastSellViewNormalization.tokenize(normQ)
        return allAccessories
            .compactMap { item -> (item: PetAccessory, score: Int)? in
                let score = searchScore(for: item, normQuery: normQ, tokens: tokens)
                return score > 0 ? (item, score) : nil
            }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.createdAt > rhs.item.createdAt
            }
            .map(\.item)
    }

    /// Sellable, type-filtered catalog ranked progressively by relevance when searching.
    var catalogResults: [PetAccessory] {
        let normQ = POSFastSellViewNormalization.normalize(catalogSearchText)
        let tokens = POSFastSellViewNormalization.tokenize(normQ)
        let filtered = allAccessories.filter { $0.pos_isSellable && catalogFilter.matches($0) }
        guard !normQ.isEmpty else { return filtered }

        return filtered
            .compactMap { item -> (item: PetAccessory, score: Int)? in
                let score = searchScore(for: item, normQuery: normQ, tokens: tokens)
                return score > 0 ? (item, score) : nil
            }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.createdAt > rhs.item.createdAt
            }
            .map(\.item)
    }

    /// Grouped catalog display items (families and singles) sorted by progressive search relevance.
    var catalogDisplayItems: [POSCatalogDisplayItem] {
        buildCatalogDisplayItems(for: catalogFilter, rawQuery: catalogSearchText)
    }

    func buildCatalogDisplayItems(for filter: POSCatalogFilter, rawQuery: String) -> [POSCatalogDisplayItem] {
        let rawTrimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let normQ = POSFastSellViewNormalization.normalize(rawTrimmed)
        let tokens = POSFastSellViewNormalization.tokenize(normQ)
        let isSearching = !normQ.isEmpty
        let matchingLens = allAccessories.filter { filter.matches($0) }

        var familyOrder: [String] = []
        var families: [String: [PetAccessory]] = [:]
        var singles: [PetAccessory] = []

        for item in matchingLens {
            let familyId = (item.productFamilyId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if familyId.isEmpty {
                singles.append(item)
            } else {
                if families[familyId] == nil {
                    familyOrder.append(familyId)
                    families[familyId] = []
                }
                families[familyId]?.append(item)
            }
        }

        struct RankedDisplayItem {
            let item: POSCatalogDisplayItem
            let score: Int
            let createdAt: Date
            let sortID: String
        }

        var ranked: [RankedDisplayItem] = []

        // Process families
        for familyId in familyOrder {
            guard let allMembers = families[familyId], !allMembers.isEmpty else { continue }
            let sortedMembers = allMembers.sorted { lhs, rhs in
                lhs.variantSortOrder == rhs.variantSortOrder
                    ? lhs.accessoryID < rhs.accessoryID
                    : lhs.variantSortOrder < rhs.variantSortOrder
            }
            let defaultOrFirst = sortedMembers.first(where: { $0.isDefaultVariant }) ?? sortedMembers.first ?? allMembers[0]

            if sortedMembers.count > 1 {
                guard sortedMembers.contains(where: { $0.pos_isSellable }) else { continue }

                if isSearching {
                    var bestScore = 0
                    var bestSellableMatch: (member: PetAccessory, score: Int)?
                    var bestAnyMatch: (member: PetAccessory, score: Int)?

                    for member in sortedMembers {
                        let s = searchScore(for: member, normQuery: normQ, tokens: tokens)
                        guard s > 0 else { continue }
                        if s > bestScore { bestScore = s }
                        if bestAnyMatch.map({ s > $0.score }) ?? true {
                            bestAnyMatch = (member, s)
                        }
                        if member.pos_isSellable && (bestSellableMatch.map({ s > $0.score }) ?? true) {
                            bestSellableMatch = (member, s)
                        }
                    }

                    guard bestScore > 0 else { continue }
                    let targetMember = bestSellableMatch?.member ?? bestAnyMatch?.member ?? defaultOrFirst
                    ranked.append(RankedDisplayItem(
                        item: .family(familyId: familyId, members: sortedMembers, primary: targetMember),
                        score: bestScore,
                        createdAt: defaultOrFirst.createdAt,
                        sortID: familyId
                    ))
                } else {
                    ranked.append(RankedDisplayItem(
                        item: .family(familyId: familyId, members: sortedMembers, primary: defaultOrFirst),
                        score: 0,
                        createdAt: defaultOrFirst.createdAt,
                        sortID: familyId
                    ))
                }
            } else if let single = sortedMembers.first, single.pos_isSellable {
                if isSearching {
                    let s = searchScore(for: single, normQuery: normQ, tokens: tokens)
                    guard s > 0 else { continue }
                    ranked.append(RankedDisplayItem(
                        item: .single(single),
                        score: s,
                        createdAt: single.createdAt,
                        sortID: single.accessoryID
                    ))
                } else {
                    ranked.append(RankedDisplayItem(
                        item: .single(single),
                        score: 0,
                        createdAt: single.createdAt,
                        sortID: single.accessoryID
                    ))
                }
            }
        }

        // Process singles
        for item in singles {
            guard item.pos_isSellable else { continue }
            if isSearching {
                let s = searchScore(for: item, normQuery: normQ, tokens: tokens)
                guard s > 0 else { continue }
                ranked.append(RankedDisplayItem(
                    item: .single(item),
                    score: s,
                    createdAt: item.createdAt,
                    sortID: item.accessoryID
                ))
            } else {
                ranked.append(RankedDisplayItem(
                    item: .single(item),
                    score: 0,
                    createdAt: item.createdAt,
                    sortID: item.accessoryID
                ))
            }
        }

        if isSearching {
            ranked.sort { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
                return lhs.sortID > rhs.sortID
            }
        }

        return ranked.map(\.item)
    }

    func progressiveDisplayCounts(for rawQuery: String) -> [POSCatalogFilter: Int] {
        let normQ = POSFastSellViewNormalization.normalize(rawQuery)
        let tokens = POSFastSellViewNormalization.tokenize(normQ)
        let isSearching = !normQ.isEmpty

        var counts: [POSCatalogFilter: Int] = [
            .all: 0, .accessories: 0, .food: 0, .medicine: 0, .livePets: 0
        ]

        struct FamilyAccum {
            var sellableMask: Int = 0
            var matchMask: Int = 0
        }
        var familyAccums: [String: FamilyAccum] = [:]

        for item in allAccessories {
            let category = POSCatalogFilter.category(for: item)
            let bit = category.bitMask
            let sellable = item.pos_isSellable
            let matched = !isSearching || searchScore(for: item, normQuery: normQ, tokens: tokens) > 0
            let familyId = (item.productFamilyId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            if familyId.isEmpty {
                if sellable && matched {
                    counts[.all, default: 0] += 1
                    counts[category, default: 0] += 1
                }
            } else {
                var acc = familyAccums[familyId] ?? FamilyAccum()
                if sellable { acc.sellableMask |= bit }
                if matched { acc.matchMask |= bit }
                familyAccums[familyId] = acc
            }
        }

        let subFilters: [POSCatalogFilter] = [.accessories, .food, .medicine, .livePets]
        for acc in familyAccums.values {
            if acc.sellableMask != 0 && acc.matchMask != 0 {
                counts[.all, default: 0] += 1
            }
            for filter in subFilters {
                let bit = filter.bitMask
                if (acc.sellableMask & bit) != 0 && (acc.matchMask & bit) != 0 {
                    counts[filter, default: 0] += 1
                }
            }
        }

        return counts
    }

    func variantMembers(for product: PetAccessory) -> [PetAccessory] {
        let familyId = (product.productFamilyId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !familyId.isEmpty else { return [] }
        return allAccessories.filter {
            ($0.productFamilyId ?? "").trimmingCharacters(in: .whitespacesAndNewlines) == familyId
        }.sorted { lhs, rhs in
            lhs.variantSortOrder == rhs.variantSortOrder
                ? lhs.accessoryID < rhs.accessoryID
                : lhs.variantSortOrder < rhs.variantSortOrder
        }
    }

    func hasVariantOptions(for product: PetAccessory) -> Bool {
        variantMembers(for: product).count > 1
    }

    /// Badges count sell units. Inventory is measured in individual pieces.
    func catalogQuantities(for item: POSCatalogDisplayItem) -> (count: Int, baseUnits: Int) {
        guard !cartItems.isEmpty else { return (0, 0) }
        let members = item.members
        var count = 0
        var baseUnits = 0
        for line in cartItems {
            guard members.contains(where: { $0.accessoryID == line.accessory.accessoryID }) else { continue }
            count += line.quantity
            baseUnits += line.baseUnitQuantity
        }
        return (count, baseUnits)
    }

    @MainActor
    func priceText(for item: POSCatalogDisplayItem, currency: (Double) -> String) -> String {
        switch item {
        case .single(let accessory):
            let price = salesChannel == .wholesale ? accessory.pos_wholesalePrice() : accessory.pos_canonicalUnitPrice
            return currency(price)
        case .family(_, let members, let primary):
            let sellable = members.filter { $0.pos_isSellable }
            let targetMembers = sellable.isEmpty ? members : sellable
            let prices = targetMembers.map { salesChannel == .wholesale ? $0.pos_wholesalePrice() : $0.pos_canonicalUnitPrice }
            guard let minP = prices.min(), let maxP = prices.max() else {
                let defaultPrice = salesChannel == .wholesale ? primary.pos_wholesalePrice() : primary.pos_canonicalUnitPrice
                return currency(defaultPrice)
            }
            if abs(minP - maxP) < 0.01 {
                return currency(minP)
            }
            return "\(currency(minP)) - \(currency(maxP))"
        }
    }

    // MARK: - Scanned code resolution

    /// Outcome of resolving a scanned code.
    ///
    /// Explicitly three-valued. A scan must never be answered by "the first
    /// thing that matched": with per-colour barcodes, silently picking one of
    /// several candidates would sell and deduct the wrong colour.
    enum POSScanResolution: Equatable {
        case resolved(PetAccessory, POSQuantityGroupInfo?)
        case ambiguous([PetAccessory])
        case notFound

        static func resolved(_ product: PetAccessory, selectedGroup: POSQuantityGroupInfo? = nil) -> POSScanResolution {
            .resolved(product, selectedGroup)
        }
    }

    /// Resolves a scanned code to exactly one sellable product.
    ///
    /// Deliberately **exact**, case-insensitive, barcode before SKU — unlike the
    /// typed-search filters above, which stay substring-based because a human
    /// typing "bag" wants every bag. A substring scan matched `BLUE-011` when
    /// `BLUE-01` was scanned, which is precisely the failure per-colour codes
    /// make dangerous.
    ///
    /// The server guarantees no two colours *within one family* share a SKU or
    /// barcode, so intra-family ambiguity cannot occur. Collisions across
    /// unrelated products still can, and are surfaced rather than guessed.
    func resolveScannedCode(_ rawCode: String) -> POSScanResolution {
        let needle = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return .notFound }

        let sellable = allAccessories.filter { $0.pos_isSellable }

        // 1. Group-specific barcode match: If an item has multiple sell units and
        // the scan matched a specific unit's barcode (e.g. carton barcode),
        // resolve directly with that unit pre-selected!
        for acc in sellable {
            let groups = acc.pos_allQuantityGroups()
            if let matchedGroup = groups.first(where: { !$0.barcode.isEmpty && $0.barcode.lowercased() == needle }) {
                return .resolved(acc, selectedGroup: matchedGroup)
            }
        }

        // 2. Barcode is the scanner's native identifier, so it wins outright: a SKU
        // that happens to equal another product's barcode must not compete.
        let barcodeMatches = sellable.filter { ($0.barcode ?? "").lowercased() == needle }
        if barcodeMatches.count == 1, let firstMatch = barcodeMatches.first { return .resolved(firstMatch, selectedGroup: nil) }
        if barcodeMatches.count > 1 { return .ambiguous(barcodeMatches) }

        let skuMatches = sellable.filter { ($0.sku ?? "").lowercased() == needle }
        if skuMatches.count == 1, let firstMatch = skuMatches.first { return .resolved(firstMatch, selectedGroup: nil) }
        if skuMatches.count > 1 { return .ambiguous(skuMatches) }

        // Last resort: the document id, which the previous substring search also
        // accepted. Exact only.
        let idMatches = sellable.filter { $0.accessoryID.lowercased() == needle }
        if idMatches.count == 1, let firstMatch = idMatches.first { return .resolved(firstMatch, selectedGroup: nil) }
        if idMatches.count > 1 { return .ambiguous(idMatches) }

        return .notFound
    }

    /// Mirrors Infra's `subtotal = roundMoney(subtotal + lineTotal)` accumulation
    /// so the asserted subtotal can never drift outside the server's tolerance.
    var cartSubtotal: Double {
        POSMoney.sum(cartItems.map { $0.lineTotal })
    }

    var discountAmount: Double {
        guard let discount = appliedDiscount else { return 0 }
        return discount.calculateAmount(subtotal: cartSubtotal)
    }

    var cartTotal: Double {
        max(0, POSMoney.round(cartSubtotal - discountAmount + deliveryFee))
    }

    var cartItemCount: Int {
        cartItems.reduce(0) { $0 + $1.quantity }
    }

    var isCheckoutBusy: Bool { isSubmitting || isPreparingReceipt }
    var hasExpiredItems: Bool { cartItems.contains { $0.isExpired } }

    var paymentMethods: [(key: String, title: String, icon: String)] { [
        ("cash", "POS_Cash", "banknote.fill"),
        ("card", "POS_Card", "creditcard.fill"),
        ("credit", "POS_Credit_PaymentMethod", "person.crop.rectangle.badge.checkmark"),
        ("cheque", "POS_Cheque", "doc.text.fill"),
        ("fawry", "POS_Fawry", "wallet.pass.fill"),
        ("bank_transfer", "POS_BankTransfer", "arrow.up.forward.app.fill")
    ] }

    func startListening() {
        PPBranchInventoryService.shared.startListeningIfNeeded()
        surfacePendingCommandIfNeeded()
        restoreCreditCommand()
        if creditAuthListener == nil {
            creditAuthListener = Auth.auth().addStateDidChangeListener { [weak self] _, user in
                let uid = user?.uid
                Task { @MainActor in
                    guard let self else { return }
                    if self.creditContextActorUID != uid { self.invalidateCreditContext() }
                    self.hideCreditReceiptOnSessionChange()
                    self.objectWillChange.send()
                }
            }
        }
        listener?.remove()
        listener = nil
        // Invalidate any snapshot already in flight from the previous
        // registration: without this, a late callback from a removed listener
        // still replaced `allAccessories` and cleared the loading state, which
        // could reprice cart lines that fall back to the canonical catalog
        // price. The exact-animal picker already uses this pattern.
        let generation = UUID()
        catalogListenerGeneration = generation
        isCatalogLoading = allAccessories.isEmpty
        catalogErrorMessage = nil
        POSLogger.info("catalog.listener.started", category: "catalog", message: "Starting PetAccessory catalog listener")

        listener = PPFirestoreListenerToken(AccessoryManager.shared().observeAllAccessories { [weak self] items, error in
            let projectedItems = items ?? []
            let projectedError = error?.localizedDescription
            Task { @MainActor in
                guard let self, self.catalogListenerGeneration == generation else { return }
                self.isCatalogLoading = false
                if let projectedError {
                    self.catalogErrorMessage = projectedError
                    POSLogger.error("catalog.listener.error", category: "catalog", message: "Catalog listener failed: \(projectedError)")
                    return
                }
                self.catalogErrorMessage = nil
                self.allAccessories = projectedItems.sorted { a, b in
                    let dateA = a.createdAt
                    let dateB = b.createdAt
                    if dateA != dateB {
                        return dateA > dateB
                    }
                    return a.accessoryID > b.accessoryID
                }
                var builtIndex: [String: POSCatalogSearchIndexEntry] = [:]
                builtIndex.reserveCapacity(self.allAccessories.count)
                for item in self.allAccessories {
                    builtIndex[item.accessoryID] = POSCatalogSearchEngine.makeIndexEntry(for: item)
                }
                self.searchIndexByID = builtIndex
                let sellableCount = self.allAccessories.filter { $0.pos_isSellable }.count
                POSLogger.info("catalog.snapshot.received", category: "catalog", message: "Catalog loaded: \(self.allAccessories.count) items (\(sellableCount) sellable in active branch)", metadata: [
                    "total": self.allAccessories.count,
                    "sellable": sellableCount,
                    "branchId": BranchContextStore.shared.activeBranch?.branchID ?? "none"
                ])
            }
        })
    }

    func retryCatalog() {
        POSLogger.info("catalog.retry", category: "catalog", message: "Retrying catalog listener")
        startListening()
    }

    func stopListening() {
        if let creditAuthListener { Auth.auth().removeStateDidChangeListener(creditAuthListener) }
        creditAuthListener = nil
        // Bump the generation first so an in-flight snapshot callback cannot
        // land after teardown.
        catalogListenerGeneration = UUID()
        listener?.remove()
        listener = nil
    }

    func quantityInCart(for accessoryID: String) -> Int {
        cartItems.filter { $0.accessory.accessoryID == accessoryID }
            .reduce(0) { $0 + $1.quantity }
    }

    func quantityInCart(for accessory: PetAccessory) -> Int {
        cartItems.filter {
            $0.accessory.accessoryID == accessory.accessoryID &&
            $0.accessory.pos_hasSameOptions(as: accessory)
        }.reduce(0) { $0 + $1.quantity }
    }

    func cartIndex(for accessoryID: String, quantityGroupID: String? = nil) -> Int? {
        if let gID = quantityGroupID {
            return cartItems.firstIndex { $0.accessory.accessoryID == accessoryID && $0.quantityGroupID == gID }
        }
        return cartItems.firstIndex { $0.accessory.accessoryID == accessoryID }
    }

    func cartIndex(matching accessory: PetAccessory, quantityGroupID: String? = nil) -> Int? {
        if let gID = quantityGroupID {
            return cartItems.firstIndex {
                $0.accessory.accessoryID == accessory.accessoryID &&
                $0.accessory.pos_hasSameOptions(as: accessory) &&
                $0.quantityGroupID == gID
            }
        }
        return cartItems.firstIndex {
            $0.accessory.accessoryID == accessory.accessoryID &&
            $0.accessory.pos_hasSameOptions(as: accessory)
        }
    }

    /// Quantity-tracked add. Individually tracked live pets never reach here —
    /// the view routes them to the exact-animal picker instead.
    /// - Returns: `true` when the cart actually changed.
    @discardableResult
    func addToCart(
        _ accessory: PetAccessory,
        group: POSQuantityGroupInfo? = nil,
        quantity: Int = 1
    ) -> Bool {
        guard !accessory.pos_isIndividuallyTrackedLivePet else {
            submitError = Language.get("POS_ExactAnimalRequired", alter: nil)
            return false
        }
        guard accessory.pos_isSellable else {
            submitError = Language.get("POS_ItemUnavailable", alter: nil)
            POSLogger.warn("cart.add_rejected", category: "cart", message: "Cannot add '\(accessory.name)': not sellable in active branch", metadata: [
                "productId": accessory.accessoryID,
                "name": accessory.name
            ])
            return false
        }
        if salesChannel == .wholesale && !accessory.pos_supportsWholesale {
            submitError = String(format: Language.get("POS_Wholesale_Not_Supported_For_Product", alter: "هذا الصنف (%@) لا يدعم البيع بالجملة."), accessory.name)
            return false
        }
        let branchStock = accessory.pos_branchStock()

        let activeGroup: POSQuantityGroupInfo
        if let explicitGroup = group {
            activeGroup = explicitGroup
        } else if salesChannel == .wholesale {
            guard let wGroup = accessory.pos_defaultWholesaleGroup() else {
                submitError = String(format: Language.get("POS_Wholesale_Not_Supported_For_Product", alter: "هذا الصنف (%@) لا يدعم البيع بالجملة."), accessory.name)
                return false
            }
            activeGroup = wGroup
        } else {
            activeGroup = accessory.pos_defaultRetailGroup()
        }

        let unitsPerGroup = max(1, activeGroup.unitsPerGroup)
        let requestedBaseUnits = quantity * unitsPerGroup
        let existingBaseUnits = cartItems
            .filter { $0.accessory.accessoryID == accessory.accessoryID }
            .reduce(into: 0) { $0 += $1.totalQuantity }

        guard existingBaseUnits + requestedBaseUnits <= branchStock else {
            let message = String(format: Language.get("POS_Stock_Capped_Format", alter: "المخزون المتاح في الفرع لا يكفي (%d قطعة)."), branchStock)
            submitError = message
            POSLogger.warn("cart.add_stock_capped", category: "cart", message: "Cannot add '\(accessory.name)': branch stock limit (\(branchStock)) reached", metadata: [
                "productId": accessory.accessoryID,
                "stock": branchStock,
                "requested": requestedBaseUnits,
                "alreadyInCart": existingBaseUnits
            ])
            return false
        }

        if let idx = cartIndex(matching: accessory, quantityGroupID: activeGroup.id) {
            cartItems[idx].quantity += quantity
            let updated = cartItems.remove(at: idx)
            cartItems.append(updated)
            POSLogger.info("cart.quantity_incremented", category: "cart", message: "Incremented '\(accessory.name)' (\(activeGroup.localizedName)) to \(updated.quantity) (Subtotal: \(cartSubtotal) QAR)", metadata: [
                "productId": accessory.accessoryID,
                "quantity": updated.quantity,
                "quantityGroupId": activeGroup.id,
                "cartTotal": cartTotal
            ])
        } else {
            var item = POSCartItem(accessory: PetAccessory.deepCopy(from: accessory), quantity: quantity)
            item.salesChannel = salesChannel.rawValue
            item.quantityGroupID = activeGroup.id
            item.quantityGroupNameAr = activeGroup.nameAr
            item.quantityGroupNameEn = activeGroup.nameEn
            item.unitsPerGroup = unitsPerGroup

            let resolvedPrice: Double
            let resolvedPriceMinor: Int
            if salesChannel == .wholesale {
                resolvedPrice = activeGroup.wholesalePrice
                resolvedPriceMinor = activeGroup.wholesalePriceMinor ?? POSMoney.minorUnits(activeGroup.wholesalePrice)
            } else {
                resolvedPrice = activeGroup.retailPrice > 0 ? activeGroup.retailPrice : accessory.pos_canonicalUnitPrice
                resolvedPriceMinor = activeGroup.retailPriceMinor ?? POSMoney.minorUnits(resolvedPrice)
            }

            item.unitGroupPrice = resolvedPrice
            item.unitGroupPriceMinor = resolvedPriceMinor
            cartItems.append(item)
            POSLogger.info("cart.item_added", category: "cart", message: "Added '\(accessory.name)' (\(activeGroup.localizedName)) x\(quantity) to cart (Price: \(resolvedPrice) QAR, Subtotal: \(cartSubtotal) QAR)", metadata: [
                "productId": accessory.accessoryID,
                "name": accessory.name,
                "unitPrice": resolvedPrice,
                "quantityGroupId": activeGroup.id,
                "cartTotal": cartTotal
            ])
        }
        invalidateSubmissionCommand()
        return true
    }

    @discardableResult
    func updateCartItemUnit(
        cartItemID: UUID,
        newGroup: POSQuantityGroupInfo,
        newQuantity: Int
    ) -> Bool {
        guard let idx = cartItems.firstIndex(where: { $0.id == cartItemID }) else { return false }
        let accessory = cartItems[idx].accessory
        let branchStock = accessory.pos_branchStock()
        let unitsPerGroup = max(1, newGroup.unitsPerGroup)
        let requestedBaseUnits = newQuantity * unitsPerGroup
        let otherBaseUnits = cartItems
            .filter { $0.accessory.accessoryID == accessory.accessoryID && $0.id != cartItemID }
            .reduce(into: 0) { $0 += $1.totalQuantity }

        guard otherBaseUnits + requestedBaseUnits <= branchStock else {
            let message = String(format: Language.get("POS_Stock_Capped_Format", alter: "المخزون المتاح في الفرع لا يكفي (%d قطعة)."), branchStock)
            submitError = message
            return false
        }

        if let existingIdx = cartItems.firstIndex(where: {
            $0.accessory.accessoryID == accessory.accessoryID &&
            $0.accessory.pos_hasSameOptions(as: accessory) &&
            $0.quantityGroupID == newGroup.id &&
            $0.id != cartItemID
        }) {
            cartItems[existingIdx].quantity += newQuantity
            cartItems.remove(at: idx)
        } else {
            cartItems[idx].quantityGroupID = newGroup.id
            cartItems[idx].quantityGroupNameAr = newGroup.nameAr
            cartItems[idx].quantityGroupNameEn = newGroup.nameEn
            cartItems[idx].unitsPerGroup = unitsPerGroup
            cartItems[idx].quantity = newQuantity

            let resolvedPrice: Double
            let resolvedPriceMinor: Int
            if salesChannel == .wholesale {
                resolvedPrice = newGroup.wholesalePrice
                resolvedPriceMinor = newGroup.wholesalePriceMinor ?? POSMoney.minorUnits(newGroup.wholesalePrice)
            } else {
                resolvedPrice = newGroup.retailPrice > 0 ? newGroup.retailPrice : accessory.pos_canonicalUnitPrice
                resolvedPriceMinor = newGroup.retailPriceMinor ?? POSMoney.minorUnits(resolvedPrice)
            }

            cartItems[idx].unitGroupPrice = resolvedPrice
            cartItems[idx].unitGroupPriceMinor = resolvedPriceMinor
        }
        invalidateSubmissionCommand()
        return true
    }

    /// Console parity: the confirmed exact-animal selection replaces the line.
    func applyUnitSelection(product: PetAccessory, units: [POSAnimalUnit]) {
        guard !units.isEmpty else { return }
        let unitIDs = units.map { $0.unitID }
        let ringTags = units.map { $0.label }
        let subSubKinds = units.compactMap { $0.subSubKindName.isEmpty ? nil : $0.subSubKindName }
        let subSubKindItems = units.compactMap { $0.subSubKindItemName.isEmpty ? nil : $0.subSubKindItemName }
        let prices: [[String: Any]] = units.map { ["unitId": $0.unitID, "unitPrice": $0.sellingPrice] }
        let lineTotal = POSMoney.round(prices.reduce(0) { $0 + POSCartItem.unitPrice(from: $1) })

        if let idx = cartIndex(for: product.accessoryID) {
            var updated = cartItems.remove(at: idx)
            updated.inventoryMode = kPOSIndividualInventoryMode
            updated.unitIDs = unitIDs
            updated.unitRingTags = ringTags
            updated.unitPrices = prices
            updated.unitSubSubKinds = subSubKinds
            updated.unitSubSubKindItems = subSubKindItems
            updated.quantity = unitIDs.count
            cartItems.append(updated)
        } else {
            var item = POSCartItem(accessory: PetAccessory.deepCopy(from: product), quantity: unitIDs.count)
            item.inventoryMode = kPOSIndividualInventoryMode
            item.unitIDs = unitIDs
            item.unitRingTags = ringTags
            item.unitPrices = prices
            item.unitSubSubKinds = subSubKinds
            item.unitSubSubKindItems = subSubKindItems
            cartItems.append(item)
        }
        POSLogger.info("cart.exact_units_bound", category: "cart", message: "Bound \(unitIDs.count) exact live units to '\(product.name)' (Line Total: \(lineTotal) QAR)", metadata: [
            "productId": product.accessoryID,
            "unitIds": unitIDs,
            "ringTags": ringTags,
            "lineTotal": lineTotal,
            "cartTotal": cartTotal
        ])
        invalidateSubmissionCommand()
    }

    func removeFromCart(_ item: POSCartItem) {
        let previousCount = cartItems.count
        cartItems.removeAll { $0.id == item.id }
        if cartItems.count != previousCount {
            POSLogger.info("cart.item_removed", category: "cart", message: "Removed '\(item.accessory.name)' from cart", metadata: [
                "productId": item.accessory.accessoryID,
                "remainingItems": cartItems.count,
                "cartTotal": cartTotal
            ])
            invalidateSubmissionCommand()
        }
    }

    var hasBranchDraft: Bool {
        !cartItems.isEmpty || selectedCustomer != nil || appliedDiscount != nil ||
        deliveryFee != 0 || attachedCheque != nil || selectedPaymentMethod != "cash" || salesChannel != .retail
    }

    private func resetBranchDraft() {
        // Keep durable credit recovery, submission tokens and completed receipts intact.
        cartItems = []
        selectedCustomer = nil
        appliedDiscount = nil
        deliveryFee = 0
        attachedCheque = nil
        selectedPaymentMethod = "cash"
        salesChannel = .retail
        unsupportedWholesaleCartItems = []
        showWholesaleReconciliationAlert = false
        priceDiscrepancy = nil
        catalogSearchText = ""
        catalogFilter = .all
    }

    func clearCart() {
        guard !cartItems.isEmpty else { return }
        let count = cartItems.count
        let total = cartTotal
        cartItems = []
        appliedDiscount = nil
        deliveryFee = 0.0
        attachedCheque = nil
        POSLogger.info("cart.cleared", category: "cart", message: "Cleared cart (\(count) items, previously \(total) QAR)")
        invalidateSubmissionCommand()
    }

    func addReservedUnitToCart(
        accessory: PetAccessory,
        unitID: String,
        ringTag: String,
        agreedPrice: Double
    ) {
        invalidateSubmissionCommand()
        if let idx = cartItems.firstIndex(where: { $0.accessory.accessoryID == accessory.accessoryID && $0.isIndividuallyTracked }) {
            var existing = cartItems.remove(at: idx)
            if !existing.unitIDs.contains(unitID) {
                existing.unitIDs.append(unitID)
                existing.unitRingTags.append(ringTag)
                existing.unitPrices.append(["unitId": unitID, "unitPrice": agreedPrice])
                existing.quantity = existing.unitIDs.count
            }
            cartItems.append(existing)
        } else {
            let item = POSCartItem(
                accessory: PetAccessory.deepCopy(from: accessory),
                quantity: 1,
                inventoryMode: kPOSIndividualInventoryMode,
                unitIDs: [unitID],
                unitRingTags: [ringTag],
                unitPrices: [["unitId": unitID, "unitPrice": agreedPrice]]
            )
            cartItems.append(item)
        }
        POSLogger.info("cart.reserved_unit_added", category: "cart", message: "Added reserved unit '\(ringTag.isEmpty ? unitID : ringTag)' for '\(accessory.name)' (Agreed: \(agreedPrice) QAR)", metadata: [
            "productId": accessory.accessoryID,
            "unitId": unitID,
            "ringTag": ringTag,
            "agreedPrice": agreedPrice
        ])
    }

    func increaseQuantity(_ item: POSCartItem) {
        guard let idx = cartItems.firstIndex(where: { $0.id == item.id }) else { return }
        guard !cartItems[idx].isIndividuallyTracked else { return }
        let branchStock = cartItems[idx].accessory.pos_branchStock()
        let unitsPerGroup = max(1, cartItems[idx].unitsPerGroup)
        let otherBaseUnits = cartItems
            .filter { $0.accessory.accessoryID == cartItems[idx].accessory.accessoryID && $0.id != cartItems[idx].id }
            .reduce(into: 0) { $0 += $1.totalQuantity }
        let nextUnits = (cartItems[idx].quantity + 1) * unitsPerGroup + otherBaseUnits
        guard nextUnits <= branchStock else { return }
        cartItems[idx].quantity += 1
        POSLogger.info("cart.quantity_increased", category: "cart", message: "Increased '\(item.accessory.name)' quantity to \(cartItems[idx].quantity)", metadata: [
            "productId": item.accessory.accessoryID,
            "quantity": cartItems[idx].quantity
        ])
        invalidateSubmissionCommand()
    }

    func decreaseQuantity(_ item: POSCartItem) {
        guard let idx = cartItems.firstIndex(where: { $0.id == item.id }) else { return }
        if cartItems[idx].isIndividuallyTracked {
            // Drop the last selected animal, or the whole line.
            if cartItems[idx].unitIDs.count <= 1 {
                cartItems.remove(at: idx)
            } else {
                cartItems[idx].unitIDs.removeLast()
                if !cartItems[idx].unitRingTags.isEmpty {
                    cartItems[idx].unitRingTags.removeLast()
                }
                if !cartItems[idx].unitPrices.isEmpty {
                    cartItems[idx].unitPrices.removeLast()
                }
                cartItems[idx].quantity = cartItems[idx].unitIDs.count
            }
            POSLogger.info("cart.exact_unit_dropped", category: "cart", message: "Dropped one exact unit from '\(item.accessory.name)'", metadata: [
                "productId": item.accessory.accessoryID
            ])
            invalidateSubmissionCommand()
            return
        }
        if cartItems[idx].quantity > 1 {
            cartItems[idx].quantity -= 1
            POSLogger.info("cart.quantity_decreased", category: "cart", message: "Decreased '\(item.accessory.name)' to \(cartItems[idx].quantity)", metadata: [
                "productId": item.accessory.accessoryID,
                "quantity": cartItems[idx].quantity
            ])
        } else {
            cartItems.remove(at: idx)
            POSLogger.info("cart.item_removed", category: "cart", message: "Removed '\(item.accessory.name)' from cart", metadata: [
                "productId": item.accessory.accessoryID
            ])
        }
        invalidateSubmissionCommand()
    }

    func decrementQuantity(for accessoryID: String) {
        guard let item = cartItems.first(where: { $0.accessory.accessoryID == accessoryID }) else { return }
        decreaseQuantity(item)
    }

    func decrementQuantity(for accessory: PetAccessory) {
        guard let item = cartItems.first(where: {
            $0.accessory.accessoryID == accessory.accessoryID &&
            $0.accessory.pos_hasSameOptions(as: accessory)
        }) else { return }
        decreaseQuantity(item)
    }

    func updateQuantity(_ item: POSCartItem, newQuantity: Int) {
        guard let idx = cartItems.firstIndex(where: { $0.id == item.id }) else { return }
        guard !cartItems[idx].isIndividuallyTracked else { return }
        if newQuantity <= 0 {
            removeFromCart(item)
            return
        }
        let branchStock = cartItems[idx].accessory.pos_branchStock()
        let unitsPerGroup = max(1, cartItems[idx].unitsPerGroup)
        let otherBaseUnits = cartItems
            .filter { $0.accessory.accessoryID == cartItems[idx].accessory.accessoryID && $0.id != cartItems[idx].id }
            .reduce(into: 0) { $0 += $1.totalQuantity }
        let availableBaseUnits = max(0, branchStock - otherBaseUnits)
        let maxGroups = availableBaseUnits / unitsPerGroup
        if maxGroups <= 0 {
            removeFromCart(item)
            return
        }
        let targetQuantity = min(newQuantity, maxGroups)
        cartItems[idx].quantity = targetQuantity
        POSLogger.info("cart.quantity_updated", category: "cart", message: "Updated '\(item.accessory.name)' quantity to \(targetQuantity)", metadata: [
            "productId": item.accessory.accessoryID,
            "quantity": targetQuantity,
            "branchStock": branchStock,
            "cartTotal": cartTotal
        ])
        invalidateSubmissionCommand()
    }

    func bringItemToFront(_ item: POSCartItem) {
        guard let idx = cartItems.firstIndex(where: { $0.id == item.id }) else { return }
        guard idx < cartItems.count - 1 else { return }
        let target = cartItems.remove(at: idx)
        cartItems.append(target)
        invalidateSubmissionCommand()
    }

    // MARK: - Customer credit (server-owned money, durable local intent)

    private var creditAccessIssueKey: String? {
        guard let uid = Auth.auth().currentUser?.uid, !uid.isEmpty,
              let staff = PPStaffAuth.shared().cachedCurrentStaff,
              staff.uid == uid, staff.isActive() else { return "POS_Credit_StaffSessionRequired" }
        guard let branchID = BranchContextStore.shared.activeBranch?.branchID, !branchID.isEmpty else {
            return "POS_Credit_BranchRequired"
        }
        guard staff.hasPermission("pos.credit.issue", inBranch: branchID),
              staff.hasPermission("pos.sell", inBranch: branchID) else { return "POS_Credit_PermissionDenied" }
        return nil
    }

    var canIssueCredit: Bool { creditAccessIssueKey == nil }
    var creditAccessMessage: String? { creditAccessIssueKey.map { Language.get($0, alter: nil) } }

    var creditHasLiveItems: Bool {
        cartItems.contains { $0.accessory.isLivePet || $0.isIndividuallyTracked || !$0.unitRingTags.isEmpty }
    }

    private func invalidateCreditContext() {
        creditContextRequestID = UUID()
        creditContextActorUID = nil
        creditContext = nil
        isLoadingCreditContext = false
    }

    private func creditSessionMatches(_ record: POSCreditPendingStore.Record) -> Bool {
        record.actorUID == Auth.auth().currentUser?.uid && record.branchID == BranchContextStore.shared.activeBranch?.branchID
    }

    private func hideCreditReceiptOnSessionChange() {
        guard let record = creditRecovery, !creditSessionMatches(record) else { return }
        creditReceiptReady = nil
        if completedReceipt?.creditSummary != nil { completedReceipt = nil }
        receiptRequestID = nil
        isPreparingReceipt = false
        creditError = Language.get("POS_Credit_SessionRequired", alter: nil)
    }

    private func restoreCreditCommand() {
        do {
            creditRecovery = try POSCreditPendingStore.load()
            creditRecoveryError = nil
            hideCreditReceiptOnSessionChange()
        } catch {
            // A corrupt or inaccessible financial intent must never be erased
            // automatically: the original request may already have committed.
            creditRecoveryError = Language.get("POS_Credit_StorageFailed", alter: nil)
        }
    }

    func loadCreditContext() {
        guard creditRecovery == nil, creditRecoveryError == nil else { return }
        invalidateCreditContext()
        guard canIssueCredit, let actorUID = Auth.auth().currentUser?.uid,
              let branchID = BranchContextStore.shared.activeBranch?.branchID else {
            creditError = creditAccessMessage ?? Language.get("POS_Credit_PermissionDenied", alter: nil)
            return
        }
        guard let customer = selectedCustomer, customer.source == "directory", !customer.id.isEmpty else {
            creditError = Language.get("POS_Credit_SelectCustomer", alter: nil)
            return
        }
        let generation = creditContextRequestID
        creditContextActorUID = actorUID
        isLoadingCreditContext = true
        creditError = nil
        PPPOSService.shared().fetchCreditCheckoutContext(customerID: customer.id, branchID: branchID) { [weak self] data, error in
            let context = data.flatMap { try? JSONDecoder().decode(POSCreditContext.self, from: $0) }
            let failure = error.map(POSSubmitFailure.init)
            Task { @MainActor in
                guard let self, self.creditContextRequestID == generation else { return }
                self.isLoadingCreditContext = false
                guard Auth.auth().currentUser?.uid == actorUID,
                      BranchContextStore.shared.activeBranch?.branchID == branchID,
                      self.selectedCustomer?.id == customer.id else { self.invalidateCreditContext(); return }
                if let context, context.customerId == customer.id, context.branchId == branchID,
                   context.currency == "QAR", context.policyVersion > 0, context.accountVersion >= 0,
                   TimeZone(identifier: context.timeZone) != nil {
                    self.creditContext = context
                } else {
                    self.creditError = self.creditFailureMessage(failure)
                }
            }
        }
    }

    @discardableResult
    func submitCreditOrder(settlement: [String: Any]) -> Bool {
        guard selectedPaymentMethod == "credit" else { return false }
        return submitOrder(creditSettlement: settlement)
    }

    private func creditFailureMessage(_ failure: POSSubmitFailure?) -> String {
        if failure?.domainCode == "POS_PRICE_DISCREPANCY" || failure?.isExactUnitConflict == true {
            return Language.get("POS_Credit_CartChanged", alter: nil)
        }
        let key: String
        switch failure?.domainCode {
        case "POS_CREDIT_APPROVAL_REQUIRED", "POS_CREDIT_APPROVAL_INVALID": key = "POS_Credit_ApprovalRequired"
        case "POS_CREDIT_POLICY_REQUIRED": key = "POS_Credit_PolicyRequired"
        case "POS_CREDIT_VERSION_CONFLICT": key = "POS_Credit_ReloadRequired"
        case "POS_CREDIT_RECONCILIATION_REQUIRED": key = "POS_Credit_ReconciliationRequired"
        case "POS_CREDIT_DISABLED": key = "POS_Credit_Disabled"
        case "POS_CREDIT_CUSTOMER_REQUIRED": key = "POS_Credit_CustomerRequired"
        case "POS_CREDIT_INELIGIBLE": key = "POS_Credit_Ineligible"
        default:
            if failure?.functionsCode == 7 { key = "POS_Credit_PermissionDenied" }
            else if failure?.functionsCode == 10 { key = "POS_Credit_ReloadRequired" }
            else { key = "POS_Credit_Unavailable" }
        }
        return Language.get(key, alter: nil)
    }

    func recoverCreditSale() {
        guard !isCheckoutBusy else { return }
        restoreCreditCommand()
        guard var record = creditRecovery else { return }
        guard creditSessionMatches(record) else {
            creditError = Language.get("POS_Credit_SessionRequired", alter: nil)
            return
        }
        creditError = nil
        // Even a locally saved confirmation is replayed through the server so
        // current permission/contact scope is rechecked before private terms
        // are displayed. This returns the immutable original issuance result.
        do {
            guard record.attempts < Int.max else { throw POSCreditPendingStore.StoreError.invalidRecord }
            record.attempts += 1
            try POSCreditPendingStore.save(record)
            creditRecovery = record
            isSubmitting = true
            let token = UUID()
            inFlightSubmissionToken = token
            dispatchCreditCommand(record, token: token)
        } catch { creditRecoveryError = Language.get("POS_Credit_StorageFailed", alter: nil) }
    }

    func cancelCreditIssue() {
        guard !isCheckoutBusy, let record = creditRecovery, creditSessionMatches(record), record.confirmedResultJSON == nil,
              let proposal = try? JSONSerialization.jsonObject(with: record.requestJSON) as? [String: Any],
              let envelope = try? JSONDecoder().decode(POSCreditPendingStore.Envelope.self, from: record.requestJSON) else { return }
        let customerID = envelope.payload.settlement.customerId
        let body: [String: Any] = ["contractVersion": 1, "action": "cancelIssue", "kind": "processTransaction", "commandId": record.commandID,
            "customerId": customerID, "branchId": record.branchID, "currency": "QAR", "proposal": proposal]
        guard let request = try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys) else { return }
        isSubmitting = true; creditError = nil
        let token = UUID(); inFlightSubmissionToken = token
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000_000)
            guard let self, self.inFlightSubmissionToken == token else { return }
            self.inFlightSubmissionToken = nil; self.isSubmitting = false
            self.creditError = Language.get("POS_Credit_RecoveryUnknown", alter: nil)
        }
        PPPOSService.shared().callCreditOperation("posCreditReviewCommand", request: request, actorUID: record.actorUID) { [weak self] data, error in
            Task { @MainActor in
                guard let self, self.inFlightSubmissionToken == token else { return }
                self.inFlightSubmissionToken = nil; self.isSubmitting = false
                guard self.creditSessionMatches(record) else { return }
                guard error == nil, let data, let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any], value["ok"] as? Bool == true,
                      value["commandId"] as? String == record.commandID, value["branchId"] as? String == record.branchID,
                      value["customerId"] as? String == customerID, value["currency"] as? String == "QAR" else {
                    self.creditError = Language.get("POS_Credit_RecoveryUnknown", alter: nil); return
                }
                if value["status"] as? String == "committed" { self.recoverCreditSale(); return }
                guard value["status"] as? String == "cancelled" else { self.creditError = Language.get("POS_Credit_RecoveryUnknown", alter: nil); return }
                do {
                    // The durable server tombstone fences late requests even if
                    // the app terminates before this local file is removed.
                    try POSCreditPendingStore.clear(commandID: record.commandID)
                    self.creditRecovery = nil; self.creditRecoveryError = nil
                    self.invalidateSubmissionCommand(); self.invalidateCreditContext()
                    self.creditError = POSCreditAccountCopy.text("Cancelled")
                } catch { self.creditRecoveryError = Language.get("POS_Credit_StorageFailed", alter: nil) }
            }
        }
    }

    func requestCreditIssueApproval() {
        guard !isCheckoutBusy, let record = creditRecovery, creditSessionMatches(record),
              let data = record.approvalRequestJSON,
              let proposal = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let envelope = try? JSONDecoder().decode(POSCreditPendingStore.Envelope.self, from: record.requestJSON)
        guard let customer = (proposal["customerId"] as? String) ?? envelope?.payload.settlement.customerId, !customer.isEmpty else { return }
        let body: [String: Any] = ["contractVersion": 1, "action": "request", "kind": "issue", "commandId": record.commandID,
            "customerId": customer, "branchId": record.branchID, "currency": "QAR", "proposal": proposal]
        guard let request = try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys) else { return }
        isSubmitting = true
        let token = UUID(); inFlightSubmissionToken = token
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000_000)
            guard let self, self.inFlightSubmissionToken == token else { return }
            self.inFlightSubmissionToken = nil; self.isSubmitting = false
            self.creditError = Language.get("POS_Credit_RecoveryUnknown", alter: nil)
        }
        PPPOSService.shared().callCreditOperation("posCreditReviewCommand", request: request, actorUID: record.actorUID) { [weak self] response, error in
            Task { @MainActor in
                guard let self, self.inFlightSubmissionToken == token else { return }
                self.inFlightSubmissionToken = nil; self.isSubmitting = false
                guard self.creditSessionMatches(record) else { return }
                self.creditError = POSCreditAccountCopy.text(error == nil && response != nil ? "ApprovalRequested" : "LoadFailed")
            }
        }
    }

    private func dispatchCreditCommand(_ record: POSCreditPendingStore.Record, token: UUID) {
        // Auth/App Check token acquisition can precede the callable timeout.
        // Bound the presentation too; a late response leaves the same durable
        // command available for server-authorized replay, never a fresh sale.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 40_000_000_000)
            guard let self, self.inFlightSubmissionToken == token else { return }
            self.inFlightSubmissionToken = nil
            self.isSubmitting = false
            self.creditError = Language.get(record.confirmedResultJSON == nil ? "POS_Credit_RecoveryUnknown" : "POS_Credit_RecoveryConfirmed", alter: nil)
        }
        PPPOSService.shared().submitFrozenCreditSale(record.requestJSON, actorUID: record.actorUID) { [weak self] result, error in
            let resultJSON = result?.creditResultJSON
            let failure = error.map(POSSubmitFailure.init)
            Task { @MainActor in
                guard let self, self.inFlightSubmissionToken == token else { return }
                self.inFlightSubmissionToken = nil
                self.isSubmitting = false
                guard self.creditSessionMatches(record) else {
                    self.creditError = Language.get("POS_Credit_SessionRequired", alter: nil)
                    return
                }
                if let failure {
                    if let proposal = failure.creditApprovalRequestJSON {
                        do {
                            var awaiting = record; awaiting.approvalRequestJSON = proposal
                            try POSCreditPendingStore.save(awaiting); self.creditRecovery = awaiting
                            self.creditError = self.creditFailureMessage(failure)
                        } catch { self.creditRecoveryError = Language.get("POS_Credit_StorageFailed", alter: nil) }
                        return
                    }
                    // A rejection never clears financial uncertainty locally.
                    // Retry identical bytes or obtain a terminal server cancellation.
                    self.creditError = self.creditFailureMessage(failure)
                    return
                }
                do {
                    guard let resultJSON else { throw POSCreditPendingStore.StoreError.invalidRecord }
                    let summary = try POSCreditReceiptSummary.confirmed(resultJSON, for: record)
                    var confirmed = record
                    confirmed.confirmedResultJSON = resultJSON
                    try POSCreditPendingStore.save(confirmed)
                    self.creditRecovery = confirmed
                    self.invalidateSubmissionCommand()
                    NotificationCenter.default.post(name: Notification.Name("PPAccountingDataDidChangeNotification"), object: nil)
                    self.fetchCreditReceipt(summary, record: confirmed)
                } catch {
                    // Keep the original bytes and command even if confirmation
                    // could not be decoded or safely persisted.
                    self.creditError = Language.get("POS_Credit_RecoveryUnknown", alter: nil)
                }
            }
        }
    }

    private func fetchCreditReceipt(_ summary: POSCreditReceiptSummary, record: POSCreditPendingStore.Record) {
        isPreparingReceipt = true
        let requestID = UUID()
        receiptRequestID = requestID
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, self.receiptRequestID == requestID else { return }
            self.receiptRequestID = nil
            self.isPreparingReceipt = false
            self.creditError = Language.get("POS_Credit_ReceiptRetry", alter: nil)
        }
        PPPOSService.shared().fetchConfirmedCreditReceipt(forTransactionID: summary.transactionId) { [weak self] receipt, error in
            let projection = receipt.map { POSCompletedReceipt(receipt: $0, creditSummary: summary) }
            let valid = error == nil && projection?.transactionID == summary.transactionId && projection?.paymentMethod == "credit"
            Task { @MainActor in
                guard let self, self.receiptRequestID == requestID else { return }
                self.receiptRequestID = nil
                self.isPreparingReceipt = false
                guard self.creditSessionMatches(record) else {
                    self.creditError = Language.get("POS_Credit_SessionRequired", alter: nil)
                    return
                }
                guard valid, let projection, POSMoney.minorUnits(projection.total) == summary.totalMinor else {
                    self.creditError = Language.get("POS_Credit_ReceiptRetry", alter: nil)
                    return
                }
                self.creditError = nil
                self.receiptNotice = String(format: Language.get("POS_Credit_Completed", alter: nil),
                    POSReceiptFormat.currency(Double(summary.amountDueMinor) / 100, code: summary.currency))
                if self.showsCreditCheckout {
                    self.creditReceiptReady = projection
                    self.showsCreditCheckout = false
                } else { self.completedReceipt = projection }
            }
        }
    }

    func presentCreditReceiptIfReady() {
        guard let record = creditRecovery, creditSessionMatches(record), let ready = creditReceiptReady else { return }
        creditReceiptReady = nil
        completedReceipt = ready
    }

    func selectPaymentMethod(_ paymentMethod: String) {
        guard paymentMethods.contains(where: { $0.key == paymentMethod }) else { return }
        // Credit stays discoverable when denied, but cannot become a tender.
        guard paymentMethod != "credit" || canIssueCredit else { return }
        guard selectedPaymentMethod != paymentMethod else { return }
        let previous = selectedPaymentMethod
        selectedPaymentMethod = paymentMethod
        POSLogger.info("payment.method_changed", category: "payment", message: "Switched payment method from \(previous) to \(paymentMethod)")
        invalidateSubmissionCommand()
    }

    private func localizedSubmitFailure(_ failure: POSSubmitFailure) -> String {
        // If the failure is a network or reachability issue, provide clear reassurance
        // that the service could not be reached and retrying is safe without duplicate sales.
        if failure.isNetworkError {
            return Language.get(
                "POS_CheckoutNetworkUnavailable",
                alter: "تعذر الوصول إلى خدمة البيع. تحقق من الاتصال ثم أعد المحاولة؛ لن يتكرر البيع عند إعادة المحاولة."
            )
        }

        // Internal, timeout and server crash failures can arrive after commit.
        // Preserve that uncertainty in the operator's recovery instruction,
        // matching the retained command key and durable pending record.
        guard failure.isDefinitiveRejection else {
            return Language.get("POS_SubmitOutcomeUnknown", alter: nil)
        }

        switch failure.domainCode {
        case "POS_INSUFFICIENT_BRANCH_STOCK":
            return Language.get(
                "POS_BranchStockUnavailable",
                alter: "مخزون الفرع غير كافٍ أو لم تتم مزامنته بعد. حدّث المخزون أو اختر فرعًا آخر ثم أعد المحاولة."
            )
        case "POS_INSUFFICIENT_STOCK":
            return Language.get(
                "POS_StockChanged",
                alter: "تغيّرت الكمية المتاحة لهذا العنصر. حدّث المنتجات ثم أعد المحاولة."
            )
        case "POS_PRODUCT_NOT_FOUND":
            return Language.get(
                "POS_ProductUnavailable",
                alter: "لم يعد أحد عناصر السلة متاحًا. حدّث المنتجات وأعد اختيار العنصر."
            )
        case "POS_INVENTORY_UNIT_BRANCH_MISMATCH", "INVENTORY_UNIT_BRANCH_MISMATCH":
            return Language.get(
                "POS_ExactUnitBranchMismatch",
                alter: "الحيوان المحدد مسجل في فرع آخر ولا يمكن بيعه من هذا الفرع. اختر حيواناً متوفراً في فرعك الحالي."
            )
        case "POS_INVENTORY_UNIT_NOT_FOUND":
            return Language.get(
                "POS_ExactUnitNotFound",
                alter: "لم يتم العثور على سجل الحيوان في المخزون. حدّث القائمة ثم أعد المحاولة."
            )
        case "POS_INVENTORY_UNIT_UNAVAILABLE":
            return Language.get(
                "POS_ExactUnitRefreshNeeded",
                alter: "تغيّر حيوان واحد أو أكثر من الحيوانات المحددة أو لم يعد متاحًا. اختر سجلات الحيوانات مرة أخرى."
            )
        case "POS_PRICE_DISCREPANCY":
            let name = failure.productName.isEmpty ? "" : " (\(failure.productName))"
            if let auth = failure.authoritativePrice, auth > 0 {
                return String(format: Language.get("POS_PriceDiscrepancy_Formatted", alter: "تغير السعر الرسمي للصنف%@ إلى %.2f ر.ق. يرجى تحديث السعر والمتابعة."), name, auth)
            }
            return Language.get("POS_PriceDiscrepancy_Generic", alter: "تغير سعر أحد الأصناف في النظام. حدّث السعر في السلة ثم أعد المحاولة.")
        case "COMMERCE_WHOLESALE_UNAVAILABLE", "POS_WHOLESALE_INELIGIBLE_PRODUCT":
            return Language.get(
                "POS_WholesaleUnavailableForProduct",
                alter: "البيع بالجملة غير متاح لهذا الصنف أو لم يتم تفعيل أسعار الجملة له."
            )
        case "COMMERCE_WHOLESALE_GROUP_DISABLED":
            return Language.get(
                "POS_WholesaleGroupDisabled",
                alter: "وحدة البيع المحددة غير مفعلة للبيع بالجملة. اختر وحدة أخرى أو عد إلى البيع القطاعي."
            )
        case "COMMERCE_BRANCH_WHOLESALE_DISABLED":
            return Language.get(
                "POS_BranchWholesaleDisabled",
                alter: "البيع بالجملة لهذا الصنف غير متاح في هذا الفرع."
            )
        case "COMMERCE_GROUP_NOT_FOUND", "COMMERCE_GROUP_INACTIVE", "COMMERCE_NO_DEFAULT_GROUP":
            return Language.get(
                "POS_QuantityGroupUnavailable",
                alter: "وحدة البيع المحددة لم تعد متاحة. حدّث قائمة المنتجات ثم أعد المحاولة."
            )
        case "COMMERCE_PRODUCT_UNAVAILABLE", "COMMERCE_PRODUCT_DELETED", "VARIANT_INACTIVE", "POS_PRODUCT_INACTIVE":
            return Language.get(
                "POS_ProductUnavailableOrDeleted",
                alter: "أحد الأصناف في السلة لم يعد متاحاً للبيع أو تم حذفه من النظام. حدّث قائمة المنتجات وأعد الاختيار."
            )
        case "PRODUCT_EXPIRED", "INVENTORY_PRODUCT_EXPIRED", "POS_PRODUCT_EXPIRED":
            return Language.get(
                "POS_ProductExpired",
                alter: "أحد الأصناف في السلة منتهي الصلاحية ولا يمكن بيعه. راجع تواريخ الصلاحية."
            )
        default:
            break
        }

        let message = failure.serverMessage.lowercased()
        if message.contains("customer reservation fields require pending status") {
            return Language.get(
                "POS_BackendSyncRequired",
                alter: "تعذر مزامنة بيانات الفرع مع خدمة البيع. حدّث التطبيق أو تواصل مع المسؤول ثم أعد المحاولة."
            )
        }
        // Only a Cloud Functions error carries these codes. Reading them off a
        // transport or service-layer error would show the wrong recovery step.
        guard failure.isFunctionsError else {
            if !failure.serverMessage.isEmpty && !failure.serverMessage.contains("The operation couldn") {
                return failure.serverMessage
            }
            return Language.get("POS_SubmitFailed", alter: "تعذر إتمام عملية البيع. حاول مرة أخرى.")
        }
        switch failure.functionsCode {
        case 3:
            // invalid-argument
            if !failure.serverMessage.isEmpty && !failure.serverMessage.hasPrefix("3 ") && !failure.serverMessage.contains("INVALID_ARGUMENT") {
                return failure.serverMessage
            }
            return Language.get(
                "POS_CheckoutInvalidArgument",
                alter: "بيانات عملية البيع غير متوافقة أو بها نقص. تحقق من الأصناف والكميات."
            )
        case 5:
            // not-found
            return Language.get(
                "POS_ProductUnavailable",
                alter: "لم يعد أحد عناصر السلة متاحًا. حدّث المنتجات وأعد اختيار العنصر."
            )
        case 6:
            // already-exists: a sale is already stored under this command key
            // with a different payload, so this attempt did not commit but an
            // earlier variant did. Reusing the key can only ever collide again.
            return Language.get(
                "POS_CheckoutCommandConflict",
                alter: "توجد عملية بيع مسجلة بنفس رقم الأمر ببيانات مختلفة. راجع سجل المبيعات للتأكد قبل إعادة البيع، ثم أنشئ عملية جديدة."
            )
        case 7:
            if message.contains("pos.sell.wholesale") || message.contains("wholesale") {
                return Language.get(
                    "POS_Wholesale_Permission_Required",
                    alter: "صلاحية البيع بالجملة غير متوفرة لهذا المستخدم."
                )
            }
            return Language.get(
                "POS_CheckoutPermissionDenied",
                alter: "ليست لديك صلاحية إتمام البيع في هذا الفرع. اختر فرعًا مسموحًا أو اطلب الصلاحية."
            )
        case 9:
            // failed-precondition
            if message.contains("branch stock") || message.contains("مخزون الفرع") {
                return Language.get(
                    "POS_BranchStockUnavailable",
                    alter: "مخزون الفرع غير كافٍ أو لم تتم مزامنته بعد. حدّث المخزون أو اختر فرعًا آخر ثم أعد المحاولة."
                )
            }
            if message.contains("insufficient stock") || message.contains("stock") || message.contains("مخزون") {
                return Language.get(
                    "POS_StockChanged",
                    alter: "تغيّرت الكمية المتاحة لهذا العنصر. حدّث المنتجات ثم أعد المحاولة."
                )
            }
            if message.contains("expired") || message.contains("صلاحية") {
                return Language.get(
                    "POS_ProductExpired",
                    alter: "أحد الأصناف في السلة منتهي الصلاحية ولا يمكن بيعه. راجع تواريخ الصلاحية."
                )
            }
            if message.contains("cash") || message.contains("نقد") {
                return Language.get(
                    "POS_InsufficientCashReceived",
                    alter: "المبلغ النقدي المستلم أقل من إجمالي الفاتورة."
                )
            }
            if !failure.serverMessage.isEmpty && !failure.serverMessage.hasPrefix("9 ") && !failure.serverMessage.contains("FAILED_PRECONDITION") {
                return failure.serverMessage
            }
            return Language.get(
                "POS_PreconditionFailed",
                alter: "تعذر إتمام العملية بسبب عدم توفر المخزون أو متطلبات الفاتورة. راجع بيانات السلة."
            )
        case 10:
            // aborted
            return Language.get(
                "POS_CheckoutAborted",
                alter: "حدث تعارض أثناء معالجة العملية في الخادم. يرجى إعادة المحاولة."
            )
        case 14:
            return Language.get(
                "POS_CheckoutNetworkUnavailable",
                alter: "تعذر الوصول إلى خدمة البيع. تحقق من الاتصال ثم أعد المحاولة؛ لن يتكرر البيع عند إعادة المحاولة."
            )
        case 16:
            return Language.get(
                "POS_CheckoutSessionExpired",
                alter: "انتهت جلسة تسجيل الدخول. سجّل الدخول مجددًا ثم أعد المحاولة."
            )
        default:
            if !failure.serverMessage.isEmpty && !failure.serverMessage.contains("INTERNAL") && !failure.serverMessage.contains("UNKNOWN") {
                return failure.serverMessage
            }
            return Language.get("POS_SubmitFailed", alter: "تعذر إتمام عملية البيع. حاول مرة أخرى.")
        }
    }

    /// - Returns: `true` when the sale was dispatched to the server. `false`
    ///   means nothing is in flight and the caller's commit affordance must
    ///   settle back to its idle state.
    @discardableResult
    func submitOrder(cashReceived: Double? = nil, creditSettlement: [String: Any]? = nil) -> Bool {
        guard !cartItems.isEmpty, !isCheckoutBusy, completedReceipt == nil else { return false }
        restoreCreditCommand()
        // Applies to every tender intentionally: switching an uncertain credit
        // sale to cash could charge the same cart twice. The original five
        // tenders are unchanged when there is no unresolved credit command.
        if selectedPaymentMethod != "credit" {
            if let record = creditRecovery {
                if record.confirmedResultJSON != nil {
                    showsCreditCheckout = true
                    return false
                } else if record.approvalRequestJSON == nil {
                    showsCreditCheckout = true
                    return false
                } else {
                    try? POSCreditPendingStore.clear(commandID: record.commandID)
                    self.creditRecovery = nil
                    self.creditRecoveryError = nil
                }
            } else {
                self.creditRecoveryError = nil
            }
        }
        guard creditRecovery == nil, creditRecoveryError == nil else {
            showsCreditCheckout = true
            return false
        }
        if selectedPaymentMethod == "credit" {
            guard creditSettlement != nil, canIssueCredit,
                  creditContextActorUID == Auth.auth().currentUser?.uid,
                  creditContext?.customerId == selectedCustomer?.id,
                  creditContext?.branchId == BranchContextStore.shared.activeBranch?.branchID else {
                creditError = Language.get("POS_Credit_ReloadRequired", alter: nil)
                return false
            }
        } else if creditSettlement != nil { return false }
        guard !isSaleExplicitlyDenied else {
            submitError = Language.get(
                "POS_CheckoutPermissionDenied",
                alter: "ليست لديك صلاحية إتمام البيع في هذا الفرع. اختر فرعًا مسموحًا أو اطلب الصلاحية."
            )
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        }
        guard salesChannel != .wholesale || canSellWholesale else {
            submitError = Language.get(
                "POS_Wholesale_Permission_Required",
                alter: "صلاحية البيع بالجملة غير متوفرة لهذا المستخدم."
            )
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        }
        guard !hasExpiredItems else {
            submitError = Language.get(
                "pos_checkout_blocked_expired",
                alter: "لا يمكن إتمام البيع: السلة تحتوي على منتج منتهي الصلاحية"
            )
            return false
        }

        for item in cartItems where !item.isIndividuallyTracked {
            let availableStock = item.accessory.pos_branchStock()
            if item.baseUnitQuantity > availableStock {
                submitError = String(
                    format: Language.get(
                        "POS_ItemStockExceeded_Format",
                        alter: "كمية الصنف (%@) تتجاوز المخزون المتوفر في الفرع (%d متوفر)."
                    ),
                    item.accessory.name,
                    availableStock
                )
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                return false
            }
        }

        // Snapshot the money before anything else so every downstream
        // consumer — assertion payload, receipt, tender validation — agrees.
        let submittedSubtotal = cartSubtotal
        let submittedDiscount = discountAmount
        let submittedDeliveryFee = deliveryFee
        let submittedTotal = cartTotal
        let isCashSale = selectedPaymentMethod == "cash"

        // A tender below the total is an operator error, not something to
        // paper over. Silently raising it to the total (the previous
        // behaviour) recorded cash that was never taken and broke drawer
        // reconciliation; the server rejects it anyway with
        // "Cash received must cover the sale total."
        if isCashSale, let tendered = cashReceived, !POSMoney.matches(tendered, submittedTotal), tendered < submittedTotal {
            submitError = String(
                format: Language.get(
                    "POS_CashReceivedBelowTotal_Format",
                    alter: "المبلغ المستلم (%.2f ر.ق) أقل من إجمالي البيع (%.2f ر.ق). صحّح المبلغ ثم أعد المحاولة."
                ),
                POSMoney.round(tendered),
                submittedTotal
            )
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return false
        }

        // No explicit tender means exact change.
        let acceptedCash = isCashSale ? max(POSMoney.round(cashReceived ?? submittedTotal), submittedTotal) : 0

        isSubmitting = true
        submitError = nil
        receiptNotice = nil

        if submissionCommandID != nil, submissionCashReceived != acceptedCash {
            invalidateSubmissionCommand()
        }
        let commandID = submissionCommandID ?? generatePOSCommandID()
        submissionCommandID = commandID
        submissionCashReceived = acceptedCash

        let submissionToken = UUID()
        inFlightSubmissionToken = submissionToken

        // The cart as actually submitted. The catalog listener can replace
        // `allAccessories` mid-flight and reprice lines that fall back to the
        // canonical catalog price, so the receipt must be built from this
        // snapshot rather than from live cart state.
        submittedCartSnapshot = cartItems

        let items: [[String: Any]] = submittedCartSnapshot.map { item in
            var payload: [String: Any] = [
                "itemID": item.accessory.accessoryID,
                "name": item.accessory.name,
                "price": item.unitPriceDisplay,
                "quantity": item.quantity,
                "salesChannel": salesChannel.rawValue,
                "quantityGroupId": item.quantityGroupID,
                "quantityGroupName": item.localizedGroupName,
                "unitsPerGroup": item.unitsPerGroup,
                "groupQuantity": item.quantity,
                "baseUnitQuantity": item.baseUnitQuantity,
                "assertedGroupPriceMinor": item.unitGroupPriceMinor > 0 ? item.unitGroupPriceMinor : POSMoney.minorUnits(item.unitPriceDisplay),
                "lineTotalMinor": POSMoney.minorUnits(item.lineTotal)
            ]
            let smartDesc = item.accessory.pos_smartVariantDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
            let isLive = item.accessory.isLivePet || item.isIndividuallyTracked || !item.unitRingTags.isEmpty
            if isLive {
                let liveLabel = Language.get("LiveAnimal", alter: "حيوان حي")
                payload["isLivePet"] = true
                payload["itemType"] = "live_pet"
                payload["variantOptionName"] = liveLabel
                payload["variantDisplayName"] = liveLabel
            } else {
                let variantName = item.accessory.pos_variantDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
                let rawVariant = smartDesc.flatMap { $0.isEmpty ? nil : $0 } ?? variantName
                if !rawVariant.isEmpty && !rawVariant.lowercased().contains("catalog_") && rawVariant != item.accessory.accessoryID && rawVariant != item.accessory.sku {
                    payload["variantOptionName"] = rawVariant
                    payload["variantDisplayName"] = rawVariant
                }
            }
            if let size = item.accessory.size?.trimmingCharacters(in: .whitespacesAndNewlines), !size.isEmpty {
                payload["size"] = size
            }
            if let weight = item.accessory.weightText?.trimmingCharacters(in: .whitespacesAndNewlines), !weight.isEmpty {
                payload["weightText"] = weight
            }
            if let snapshot = item.accessory.selectedOptionsSnapshot, !snapshot.isEmpty {
                payload["selectedOptionsSnapshot"] = snapshot
            }
            if let colorDict = item.accessory.variantColorDictionary {
                if let nameAr = colorDict["nameAr"] as? String, !nameAr.isEmpty {
                    payload["variantColorName"] = nameAr
                }
                if let nameEn = colorDict["nameEn"] as? String, !nameEn.isEmpty {
                    payload["variantColorNameEn"] = nameEn
                }
            }
            if let axis = item.accessory.variantAxis, !axis.isEmpty {
                payload["variantAxis"] = axis
            }
            if item.accessory.isVariant || item.accessory.belongsToVariantFamily || item.accessory.pos_hasRealColor || (smartDesc?.isEmpty == false) {
                payload["isVariant"] = true
            }
            if let lotId = item.lotId {
                payload["lotId"] = lotId
            }
            if let lotNumber = item.lotNumber {
                payload["lotNumber"] = lotNumber
            }
            if item.isIndividuallyTracked {
                payload["inventoryMode"] = kPOSIndividualInventoryMode
                payload["unitIds"] = item.unitIDs
                payload["unitPrices"] = item.unitPrices
                if !item.unitRingTags.isEmpty {
                    payload["unitRingTags"] = item.unitRingTags
                }
                if !item.unitSubSubKinds.isEmpty {
                    payload["unitSubSubKinds"] = item.unitSubSubKinds
                }
                if !item.unitSubSubKindItems.isEmpty {
                    payload["unitSubSubKindItems"] = item.unitSubSubKindItems
                }
            }
            return payload
        }

        let customerName = selectedCustomer?.name
        let customerPhone = selectedCustomer?.phone
        let posCustomerID = selectedCustomer?.id
        let activeBranchId = BranchContextStore.shared.activeBranch?.branchID
        let submittedPaymentMethod = selectedPaymentMethod

        if let creditSettlement {
            // The exact same cart mapping feeds ordinary and credit checkout.
            // Persist the immutable command before any network dispatch.
            guard let actorUID = Auth.auth().currentUser?.uid, let branchID = activeBranchId else {
                isSubmitting = false
                inFlightSubmissionToken = nil
                creditError = Language.get("POS_Credit_SessionRequired", alter: nil)
                return false
            }
            do {
                let request = try PPPOSService.shared().prepareCreditSale(items: items, subtotal: submittedSubtotal,
                    discount: submittedDiscount, deliveryFee: submittedDeliveryFee, total: submittedTotal,
                    commandID: commandID, branchID: branchID, salesChannel: salesChannel.rawValue, settlement: creditSettlement)
                let record = POSCreditPendingStore.Record(actorUID: actorUID, branchID: branchID, commandID: commandID,
                    requestJSON: request, createdAt: Date(), attempts: 1)
                try POSCreditPendingStore.save(record)
                creditRecovery = record
                dispatchCreditCommand(record, token: submissionToken)
                return true
            } catch {
                isSubmitting = false
                inFlightSubmissionToken = nil
                creditError = Language.get("POS_Credit_StorageFailed", alter: nil)
                restoreCreditCommand()
                return false
            }
        }

        var checkoutMetadata: [String: Any] = [
            "commandId": commandID,
            "itemsCount": items.count,
            "subtotal": submittedSubtotal,
            "discount": submittedDiscount,
            "deliveryFee": submittedDeliveryFee,
            "total": submittedTotal,
            "paymentMethod": submittedPaymentMethod,
            "acceptedCash": acceptedCash,
            "branchId": activeBranchId ?? "none"
        ]
        if submittedPaymentMethod == "cheque", let cheque = attachedCheque {
            checkoutMetadata["chequeNumber"] = cheque.chequeNumber
            checkoutMetadata["chequeBank"] = cheque.bankName
            if let amount = cheque.amount {
                checkoutMetadata["chequeAmount"] = amount
            }
        }

        POSLogger.info("checkout.initiated", category: "checkout", traceID: commandID, message: "Initiating checkout: \(items.count) line items (Total: \(submittedTotal) QAR via \(submittedPaymentMethod))", metadata: checkoutMetadata)

        // Survive process death: if the app is killed between dispatch and
        // response the in-memory command ID is gone, and a fresh retry would
        // mint a new one and bill the customer twice.
        POSPendingCommandStore.record(commandID: commandID, total: submittedTotal, itemCount: items.count)

        PPPOSService.shared().submitPOSOrder(
            withItems: items,
            subtotal: submittedSubtotal,
            discount: submittedDiscount,
            deliveryFee: submittedDeliveryFee,
            total: submittedTotal,
            paymentMethod: submittedPaymentMethod,
            cashReceived: isCashSale ? NSNumber(value: acceptedCash) : nil,
            commandID: commandID,
            customerName: customerName,
            customerPhone: customerPhone,
            posCustomerID: posCustomerID,
            branchID: activeBranchId,
            salesChannel: salesChannel.rawValue
        ) { [weak self] result, error in
            // Project ObjC/Foundation values before crossing into MainActor.
            let transactionID = result?.transactionID ?? ""
            let serverTotal = result?.total ?? 0
            let serverCurrency = result?.currency ?? ""
            let wasIdempotentReplay = result?.isIdempotent ?? false
            let failure = error.map(POSSubmitFailure.init)

            Task { @MainActor in
                guard let self, self.inFlightSubmissionToken == submissionToken else { return }
                self.inFlightSubmissionToken = nil
                // Cleared exactly once, on every branch, so the blocking
                // overlay can never outlive the request.
                self.isSubmitting = false

                if let failure {
                    POSLogger.error("checkout.failed", category: "checkout", traceID: commandID, message: "Checkout failed: \(failure.serverMessage)", metadata: [
                        "domainCode": failure.domainCode,
                        "productId": failure.productID,
                        "unitId": failure.unitID,
                        "ringTag": failure.ringTag,
                        "functionsCode": failure.functionsCode
                    ])

                    // A definitively rejected command never reached a committed
                    // state, so there is nothing left to reconcile.
                    if failure.isDefinitiveRejection {
                        POSPendingCommandStore.clear()
                    }

                    // `already-exists` means this command key is permanently
                    // bound to a different payload. Retaining it would make
                    // every retry collide forever, dead-ending the sale, so the
                    // key is released and the next attempt mints a fresh one.
                    if failure.isCommandKeyConflict {
                        self.invalidateSubmissionCommand()
                    }

                    if failure.domainCode == "POS_PRICE_DISCREPANCY",
                       let authPrice = failure.authoritativePrice, authPrice > 0 {
                        let subPrice = failure.submittedPrice ?? 0
                        let name = !failure.productName.isEmpty
                            ? failure.productName
                            : (self.cartItems.first(where: { $0.accessory.accessoryID == failure.productID })?.accessory.name ?? failure.productID)
                        self.priceDiscrepancy = POSPriceDiscrepancyItem(
                            productID: failure.productID,
                            productName: name,
                            submittedPrice: subPrice,
                            authoritativePrice: authPrice
                        )
                        self.invalidateSubmissionCommand()
                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                        return
                    }

                    // The server names the offending animal; drop those lines so
                    // the operator reselects instead of retrying a dead unit.
                    // Only unit-level conflicts justify mutating the cart — a
                    // stock or permission error is retryable and must not
                    // silently delete the operator's selection.
                    if failure.isExactUnitConflict,
                       self.discardStaleExactUnits(
                        productID: failure.productID,
                        unitID: failure.unitID,
                        ringTag: failure.ringTag
                       ) {
                        self.invalidateSubmissionCommand()
                    }
                    self.submitError = self.localizedSubmitFailure(failure)
                    return
                }

                guard !transactionID.isEmpty else {
                    POSLogger.error("checkout.missing_txnid", category: "checkout", traceID: commandID, message: "Server did not return a valid transaction ID")
                    // The server may already have committed the command. Keep
                    // its ID so Retry is idempotent instead of creating a sale,
                    // keep the persisted record so a relaunch still warns, and
                    // say plainly that the outcome is unknown — telling the
                    // operator it simply "failed" invites a duplicate sale.
                    self.submitError = Language.get(
                        "POS_SubmitOutcomeUnknown",
                        alter: "لم يتأكد اكتمال البيع. قد تكون العملية سُجلت بالفعل — تحقق من سجل المبيعات قبل إعادة البيع. إعادة المحاولة آمنة ولن تُنشئ عملية مكررة."
                    )
                    return
                }

                POSLogger.info("checkout.success", category: "checkout", traceID: commandID, message: "Sale committed with txn: \(transactionID) (Total: \(serverTotal) \(serverCurrency))", metadata: [
                    "transactionId": transactionID,
                    "serverTotal": serverTotal,
                    "serverCurrency": serverCurrency,
                    "idempotentReplay": wasIdempotentReplay,
                    "paymentMethod": submittedPaymentMethod
                ])

                // The sale is committed and reconciled; nothing to recover.
                POSPendingCommandStore.clear()

                // The server is the money authority. If its total disagrees
                // with what was asserted, print the server's number and say so
                // rather than issuing a receipt whose lines do not add up.
                let authoritativeTotal = serverTotal > 0 ? serverTotal : submittedTotal
                let totalsDisagree = serverTotal > 0 && !POSMoney.matches(serverTotal, submittedTotal)
                if totalsDisagree {
                    POSLogger.warn("checkout.total_mismatch", category: "checkout", traceID: commandID, message: "Server total \(serverTotal) differs from submitted total \(submittedTotal)", metadata: [
                        "serverTotal": serverTotal,
                        "submittedTotal": submittedTotal
                    ])
                }

                let fallbackReceipt = POSCompletedReceipt(
                    transactionID: transactionID,
                    subtotal: submittedSubtotal,
                    discount: submittedDiscount,
                    deliveryFee: submittedDeliveryFee,
                    total: authoritativeTotal,
                    currency: serverCurrency,
                    paymentMethod: submittedPaymentMethod,
                    cashReceived: acceptedCash,
                    cartItems: self.submittedCartSnapshot,
                    customerName: customerName ?? "",
                    customerPhone: customerPhone ?? ""
                )
                NotificationCenter.default.post(name: Notification.Name("PPAccountingDataDidChangeNotification"), object: nil)
                self.invalidateSubmissionCommand()
                self.isPreparingReceipt = true
                let receiptRequestID = UUID()
                self.receiptRequestID = receiptRequestID
                let mismatchNotice = totalsDisagree
                    ? Language.get(
                        "POS_Receipt_TotalMismatchNotice",
                        alter: "تم اعتماد البيع بالإجمالي المسجل في النظام، وهو يختلف عن الإجمالي المعروض في السلة. راجع أسعار الأصناف."
                    )
                    : nil

                // A receipt must never leave the operator trapped behind a
                // network-dependent loading state after the sale committed.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    guard let self, self.receiptRequestID == receiptRequestID else { return }
                    self.receiptRequestID = nil
                    self.isPreparingReceipt = false
                    self.receiptNotice = mismatchNotice ?? Language.get(
                        "POS_Receipt_PartialNotice",
                        alter: "تمت عملية البيع، لكن تعذر تحديث بعض تفاصيل الإيصال من الخادم. تم تجهيز إيصال مؤكد بالبيانات المتاحة ويمكن طباعته أو مشاركته."
                    )
                    self.completedReceipt = fallbackReceipt
                }

                PPPOSService.shared().fetchPOSReceipt(forTransactionID: transactionID) { [weak self] receipt, receiptError in
                    let authoritativeReceipt = receipt.map(POSCompletedReceipt.init(receipt:))
                    let needsFallback = receiptError != nil || authoritativeReceipt == nil

                    Task { @MainActor in
                        guard let self, self.receiptRequestID == receiptRequestID else { return }
                        self.receiptRequestID = nil
                        self.isPreparingReceipt = false
                        if needsFallback {
                            self.receiptNotice = mismatchNotice ?? Language.get(
                                "POS_Receipt_PartialNotice",
                                alter: "تمت عملية البيع، لكن تعذر تحديث بعض تفاصيل الإيصال من الخادم. تم تجهيز إيصال مؤكد بالبيانات المتاحة ويمكن طباعته أو مشاركته."
                            )
                        } else {
                            self.receiptNotice = mismatchNotice
                        }
                        self.completedReceipt = authoritativeReceipt ?? fallbackReceipt
                    }
                }
            }
        }

        return true
    }

    /// Clear the completed cart only after the receipt workflow is dismissed.
    /// Keeping the accepted cart snapshot alive makes the PDF fallback safe if
    /// the authoritative transaction read is briefly unavailable.
    ///
    /// This resets the **whole** commercial context. Previously it cleared only
    /// the cart, so the next customer silently inherited the last sale's
    /// discount and customer attribution — a money and audit defect, since the
    /// operator had no indication a discount was still armed.
    func acknowledgeCompletedReceipt() {
        guard let acknowledged = completedReceipt else { return }
        if acknowledged.creditSummary != nil, let record = creditRecovery,
           creditSessionMatches(record), record.confirmedResultJSON != nil {
            do {
                try POSCreditPendingStore.clear(commandID: record.commandID)
                creditRecovery = nil
                creditRecoveryError = nil
            } catch { creditRecoveryError = Language.get("POS_Credit_StorageFailed", alter: nil) }
        }
        receiptRequestID = nil
        completedReceipt = nil
        receiptNotice = nil
        cartItems = []
        searchText = ""
        attachedCheque = nil
        appliedDiscount = nil
        deliveryFee = 0.0
        selectedCustomer = nil
        if selectedPaymentMethod == "credit" { selectedPaymentMethod = "cash" }
        submitError = nil
        priceDiscrepancy = nil
        unsupportedWholesaleCartItems = []
        showWholesaleReconciliationAlert = false
        submittedCartSnapshot = []
        invalidateSubmissionCommand()
        POSLogger.info("cart.reset_after_sale", category: "cart", message: "Cart, discount and customer cleared after completing the sale")
    }

    /// Server rejected specific animals — drop those lines so the operator reselects.
    private func discardStaleExactUnits(productID: String, unitID: String, ringTag: String) -> Bool {
        guard !productID.isEmpty || !unitID.isEmpty || !ringTag.isEmpty else { return false }

        let before = cartItems.count
        cartItems.removeAll { item in
            guard item.isIndividuallyTracked else { return false }
            if !productID.isEmpty, item.accessory.accessoryID == productID { return true }
            if !unitID.isEmpty, item.unitIDs.contains(unitID) { return true }
            if !ringTag.isEmpty, item.unitRingTags.contains(ringTag) { return true }
            return false
        }
        return cartItems.count != before
    }

    private func invalidateSubmissionCommand() {
        submissionCommandID = nil
        submissionCashReceived = nil
    }

    /// Warn once when a previous session dispatched a sale whose outcome was
    /// never observed, so the operator reconciles against POS history instead
    /// of ringing the same sale again.
    private func surfacePendingCommandIfNeeded() {
        guard inFlightSubmissionToken == nil, let pending = POSPendingCommandStore.pending() else { return }
        POSPendingCommandStore.clear()
        POSLogger.warn(
            "checkout.unconfirmed_recovered",
            category: "checkout",
            traceID: pending.commandID,
            message: "Found a dispatched POS command with no observed outcome",
            metadata: [
                "commandId": pending.commandID,
                "total": pending.total,
                "itemCount": pending.itemCount
            ]
        )
        unconfirmedSaleNotice = String(
            format: Language.get(
                "POS_UnconfirmedSaleNotice_Format",
                alter: "عملية بيع سابقة بقيمة %.2f ر.ق لم يتأكد اكتمالها (رقم الأمر %@). راجع سجل المبيعات قبل إعادة بيع نفس الأصناف."
            ),
            POSMoney.round(pending.total),
            pending.commandID
        )
    }

    func acknowledgeUnconfirmedSaleNotice() {
        unconfirmedSaleNotice = nil
    }

    private func generatePOSCommandID() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMddHHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Qatar") ?? TimeZone.current
        let timestamp = formatter.string(from: Date())
        let entropy = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6).uppercased()
        return "PPPOS-\(timestamp)\(entropy)"
    }
}

// MARK: - Fly To Cart

private struct POSFlyPayload: Identifiable {
    let id = UUID()
    let accessory: PetAccessory
    let start: CGRect
    let end: CGRect
}

/// Apple-grade toss: a ghost of the tapped tile arcs into the cart summary,
/// shrinking and fading on arrival. Driven by one animatable progress value so
/// the curve stays smooth and interruptible.
private struct POSFlyArc: ViewModifier, Animatable {
    var progress: CGFloat
    let start: CGPoint
    let end: CGPoint
    let control: CGPoint

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - (0.66 * progress))
            .opacity(progress > 0.8 ? Double((1 - progress) / 0.2) : 1)
            .rotationEffect(.degrees(Double(progress) * 12))
            .position(point(at: progress))
    }

    private func point(at t: CGFloat) -> CGPoint {
        let inverse = 1 - t
        return CGPoint(
            x: inverse * inverse * start.x + 2 * inverse * t * control.x + t * t * end.x,
            y: inverse * inverse * start.y + 2 * inverse * t * control.y + t * t * end.y
        )
    }
}

// MARK: - POS FastSell View

// Outline glyphs used by the approved POS header. Their 24-point geometry keeps
// optical weight consistent across the compact field and navigation sizes.
private struct POSHeaderIcon: View {
    enum Kind { case back, down, plus, reservation, search, scan, filter }
    let kind: Kind
    let size: CGFloat

    init(_ kind: Kind, size: CGFloat) {
        self.kind = kind
        self.size = size
    }

    var body: some View {
        Glyph(kind: kind)
            .stroke(style: StrokeStyle(lineWidth: size * 1.8 / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private struct Glyph: Shape {
        let kind: Kind

        func path(in rect: CGRect) -> Path {
            var path = Path()
            func line(_ coordinates: [(CGFloat, CGFloat)]) {
                guard let first = coordinates.first else { return }
                path.move(to: CGPoint(x: first.0, y: first.1))
                for point in coordinates.dropFirst() {
                    path.addLine(to: CGPoint(x: point.0, y: point.1))
                }
            }
            switch kind {
            case .back:
                line([(15, 18), (9, 12), (15, 6)])
            case .down:
                line([(6, 9), (12, 15), (18, 9)])
            case .plus:
                line([(12, 5), (12, 19)])
                line([(5, 12), (19, 12)])
            case .reservation:
                path.move(to: CGPoint(x: 19, y: 21))
                path.addLine(to: CGPoint(x: 12, y: 17))
                path.addLine(to: CGPoint(x: 5, y: 21))
                path.addLine(to: CGPoint(x: 5, y: 5))
                path.addQuadCurve(to: CGPoint(x: 7, y: 3), control: CGPoint(x: 5, y: 3))
                path.addLine(to: CGPoint(x: 17, y: 3))
                path.addQuadCurve(to: CGPoint(x: 19, y: 5), control: CGPoint(x: 19, y: 3))
                path.closeSubpath()
                line([(9, 10), (11, 12), (15, 8)])
            case .search:
                path.addEllipse(in: CGRect(x: 3, y: 3, width: 16, height: 16))
                line([(21, 21), (16.65, 16.65)])
            case .scan:
                line([(4, 7), (4, 4), (7, 4)])
                line([(17, 4), (20, 4), (20, 7)])
                line([(20, 17), (20, 20), (17, 20)])
                line([(7, 20), (4, 20), (4, 17)])
                line([(8, 8), (8, 16)])
                line([(12, 8), (12, 16)])
                line([(16, 8), (16, 16)])
            case .filter:
                line([(21, 4), (14, 4)]); line([(10, 4), (3, 4)])
                line([(21, 12), (12, 12)]); line([(8, 12), (3, 12)])
                line([(21, 20), (16, 20)]); line([(12, 20), (3, 20)])
                line([(14, 2), (14, 6)]); line([(8, 10), (8, 14)]); line([(16, 18), (16, 22)])
            }
            return path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
        }
    }
}

extension View {
    @MainActor @ViewBuilder
    func posRegisterSheet<Sheet: View>(
        isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Sheet
    ) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content().posRegisterPage()
        }
    }

    @MainActor @ViewBuilder
    func posRegisterPage() -> some View {
        if #available(iOS 18.0, *), UIDevice.current.userInterfaceIdiom == .pad {
            presentationSizing(.page)
        } else {
            self
        }
    }
}

private extension View {
    // These single-step editors have no detail destination on iPad.
    @MainActor @ViewBuilder
    func posSingleColumnEditor() -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            navigationViewStyle(.stack)
        } else {
            self
        }
    }
}

struct AdminPOSFastSellView: View {
    let session: AdminSession
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var commandEnglishTitleSize: CGFloat = 24
    @ScaledMetric(relativeTo: .body) private var commandEnglishSearchSize: CGFloat = 14
    @ScaledMetric(relativeTo: .caption) private var commandEnglishBranchSize: CGFloat = 12
    @FocusState private var isSearchFocused: Bool
    @StateObject private var viewModel = POSFastSellViewModel()
    @StateObject private var unitPicker = POSUnitPickerState()
    @StateObject private var variantPicker = POSVariantPickerState()
    @StateObject private var sellUnitPicker = POSSellUnitPickerState()
    @State private var pendingVariantHandoff: POSVariantPickerHandoff?
    @ObservedObject private var branchStore = BranchContextStore.shared
    @State private var isBranchPickerVisible = false
    @State private var pendingBranchID: String?
    @State private var confirmsBranchChange = false
    @State private var branchSelectionFailed = false
    @State private var showsReservedLivePets = false
    @State private var showsDeepLogInspector = false
    @State private var showsWholesaleInbox = false
    @State private var showsCustomerPicker = false
    @State private var showsItemPicker = false
    @State private var isShowingScanner = false
    @State private var showsDiscountSheet = false
    @State private var showsDeliveryFeeSheet = false
    @State private var showsCategoryLens = false
    @State private var showsHistorySheet = false
    @State private var lastScannedCode: String?
    /// Products a scanned code resolved to when it matched more than one.
    /// Non-empty means the operator must choose; nothing is added until they do.
    @State private var scanAmbiguousMatches: [PetAccessory] = []
    @State private var animalSearchQuery = ""
    @State private var quantityEditingItem: POSCartItem? = nil

    // Scroll header pinning & collapse choreography
    @State private var isTransactionContextCollapsed = false
    @State private var lastCatalogDragY: CGFloat = 0
    @State private var catalogDirectionalTravel: CGFloat = 0
    @State private var transactionContextHeight: CGFloat?

    // Fly-to-cart choreography
    @State private var flyPayload: POSFlyPayload?
    @State private var flyProgress: CGFloat = 0
    @State private var cartAnchor: CGRect = .zero
    @State private var cartPulse: CGFloat = 1

    init(session: AdminSession, onDismiss: (() -> Void)? = nil) {
        self.session = session
        self.onDismiss = onDismiss
    }

    private func dismissKeyboard() {
        if isSearchFocused {
            isSearchFocused = false
        }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    var body: some View {
        posContent
            .onChange(of: isSearchFocused) { focused in
                if !focused { isTransactionContextCollapsed = false }
            }
            .onChange(of: viewModel.catalogFilter) { _ in
                isTransactionContextCollapsed = false
            }
            .sheet(isPresented: $isBranchPickerVisible, onDismiss: reviewPendingBranch) {
                // Defer mutation until the picker has dismissed. Its active row
                // stays in place and Cancel leaves the current sale untouched.
                PPBranchSelectionGateView(allowGlobalAccess: false, onSelectBranch: { branch in
                    pendingBranchID = branch.branchID
                })
            }
            .alert(branchChangeTitle, isPresented: $confirmsBranchChange) {
                Button(Language.get("Cancel", alter: nil), role: .cancel) { pendingBranchID = nil }
                Button(Language.get("POS_Switch_Clear", alter: nil), role: .destructive) { applyPendingBranch() }
            } message: {
                Text(Language.get("POS_Switch_Warning", alter: nil))
            }
            .alert(Language.get("BranchContext_Selection_Failed", alter: nil), isPresented: $branchSelectionFailed) {
                Button(Language.get("OK", alter: nil), role: .cancel) {}
            }
            .onChange(of: branchStore.activeBranch?.branchID) { _ in
                scanAmbiguousMatches = []
                lastScannedCode = nil
                isTransactionContextCollapsed = false
                flyPayload = nil
                if UIDevice.current.userInterfaceIdiom == .pad {
                    pendingVariantHandoff = nil
                    if variantPicker.isPresented { variantPicker.close() }
                }
            }
            .onChange(of: variantPicker.isPresented) { visible in
                if !visible && UIDevice.current.userInterfaceIdiom == .pad {
                    completeVariantPickerHandoff()
                }
            }
            .enableSwipeToPop(isEnabled: !viewModel.isCheckoutBusy && !showsInlineVariants) {
                dismissKeyboard()
                guard !viewModel.isCheckoutBusy else {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    return
                }
                if let onDismiss {
                    onDismiss()
                } else {
                    dismiss()
                }
            }
    }

    private var branchChangeTitle: String {
        let name = branchStore.availableBranches.first { $0.branchID == pendingBranchID }?.localizedName() ?? ""
        return String(format: Language.get("POS_Switch_Title", alter: nil), name)
    }

    private func reviewPendingBranch() {
        guard let id = pendingBranchID, id != branchStore.activeBranch?.branchID else {
            pendingBranchID = nil
            return
        }
        if viewModel.hasBranchDraft {
            confirmsBranchChange = true
        } else {
            applyPendingBranch()
        }
    }

    private func applyPendingBranch() {
        defer { pendingBranchID = nil }
        guard let id = pendingBranchID, id != branchStore.activeBranch?.branchID else { return }
        guard !viewModel.isCheckoutBusy, viewModel.completedReceipt == nil,
              let branch = branchStore.availableBranches.first(where: { $0.branchID == id }),
              branchStore.selectBranch(branch) else {
            branchSelectionFailed = true
            return
        }
    }

    private var showsInlineVariants: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && variantPicker.isPresented
    }

    private var posContent: some View {
        ZStack(alignment: .bottom) {
            AdminSurface.background
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissKeyboard()
                }

            GeometryReader { geometry in
                // The UIKit POS host intentionally extends its SwiftUI root
                // under the status bar and home indicator. Add only the clearance missing here.
                let topClearance = max(0, PPStatusBarHelper.statusBarHeight - geometry.frame(in: .global).minY)
                let windowBottomSafeArea: CGFloat = {
                    let windows = UIApplication.shared.connectedScenes
                        .compactMap { $0 as? UIWindowScene }
                        .flatMap(\.windows)
                    if let keyWindow = windows.first(where: \.isKeyWindow) {
                        return keyWindow.safeAreaInsets.bottom
                    }
                    return windows.first(where: { $0.safeAreaInsets.bottom > 0 })?.safeAreaInsets.bottom ?? 0
                }()
                let bottomClearance = max(geometry.safeAreaInsets.bottom, windowBottomSafeArea)
                let isPad = UIDevice.current.userInterfaceIdiom == .pad
                let width = geometry.size.width
                let padCounter = isPad && width >= (dynamicTypeSize >= .xxLarge ? 920 : 744)
                    && !usesExpandedHeaderLayout
                let wideCounter = isPad ? padCounter : width >= 900 && !dynamicTypeSize.isAccessibilitySize
                let counterWidth = padCounter ? min(472, max(360, width * 0.36)) : min(420, width * 0.36)
                let gap: CGFloat = padCounter ? 0 : 12
                let catalogWidth = wideCounter ? width - counterWidth - gap : width
                let layout = wideCounter
                    ? AnyLayout(HStackLayout(alignment: .top, spacing: gap))
                    : AnyLayout(VStackLayout(spacing: 0))
                VStack(spacing: 0) {
                    if padCounter && (!isSearchFocused || geometry.size.height >= 460) {
                        padRegisterHeader(width: width)
                            .disabled(showsInlineVariants)
                            .allowsHitTesting(!showsInlineVariants)
                            .accessibilityHidden(showsInlineVariants)
                    }
                    layout {
                        registerCatalog(width: catalogWidth, height: max(160, geometry.size.height - topClearance), padCounter: padCounter)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .layoutPriority(1)
                        if wideCounter || !viewModel.cartItems.isEmpty {
                            POSApexFlightDeck(
                                viewModel: viewModel,
                                currency: { formatCurrency($0) },
                                cartPulse: cartPulse,
                                availableHeight: max(160, geometry.size.height - topClearance),
                                bottomSafeAreaInset: wideCounter ? 0 : bottomClearance,
                                isSidePanel: wideCounter,
                                isPadCounter: padCounter,
                                isSearching: isSearchFocused && !wideCounter,
                                endSearch: dismissKeyboard,
                                onOpenUnitPicker: { openUnitPicker(for: $0) },
                                onOpenDiscount: {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    showsDiscountSheet = true
                                },
                                onOpenDeliveryFee: {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    showsDeliveryFeeSheet = true
                                },
                                onClearCart: {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8)) {
                                        viewModel.clearCart()
                                    }
                                },
                                onTapQuantity: { item in
                                    handleQuantityTap(for: item)
                                },
                                onOpenSellUnitPicker: { item in
                                    openSellUnitPicker(for: item.accessory, cartItem: item)
                                }
                            )
                            .frame(width: wideCounter ? counterWidth : nil)
                            .fixedSize(horizontal: false, vertical: !padCounter)
                            .layoutPriority(2)
                            .padding(.top, wideCounter && !padCounter ? 8 : 0)
                            .frame(height: showsInlineVariants && !padCounter ? 0 : nil)
                            .opacity(showsInlineVariants && !padCounter ? 0 : 1)
                            .disabled(showsInlineVariants)
                            .allowsHitTesting(!showsInlineVariants)
                            .accessibilityHidden(showsInlineVariants)
                        }
                    }
                }
                .padding(.bottom, padCounter ? bottomClearance : 0)
                .disabled(viewModel.isCheckoutBusy)
                .accessibilityHidden(viewModel.isCheckoutBusy)
                .padding(.top, topClearance)
                .background(alignment: .top) {
                    commandPaper.frame(height: topClearance)
                }
            }

            if let payload = flyPayload {
                flyingGhost(payload)
                    .allowsHitTesting(false)
            }

            if viewModel.isCheckoutBusy {
                Color.black.opacity(colorScheme == .dark ? 0.25 : 0.08)
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                // Two distinct phases: the callable is still in flight vs. the
                // sale is committed and the authoritative receipt is being
                // fetched. They are not interchangeable — the second is no
                // longer cancellable and must not read as "still selling".
                AdminLoadingOverlay(
                    message: viewModel.isPreparingReceipt
                        ? Language.get("POS_Receipt_Preparing", alter: "جارٍ تجهيز الإيصال...")
                        : Language.get("POS_Submitting", alter: "جارٍ إتمام البيع...")
                )
                .ignoresSafeArea()
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            }

        }
        .coordinateSpace(name: POSFastSellSpace.root)
        .onPreferenceChange(POSCartAnchorKey.self) { frame in
            if frame != .zero && frame != cartAnchor { cartAnchor = frame }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .sheet(item: $quantityEditingItem) { item in
            let branchStock = item.accessory.pos_branchStock()
            let unitsPerGroup = max(1, item.unitsPerGroup)
            let maxGroups = branchStock / unitsPerGroup
            let safeMaxGroups = max(0, maxGroups)
            let imageURL = PetAccessory.firstImageURL(for: item.accessory)

            let specimen = PPTactileSpecimenInfo(
                title: item.accessory.name ?? "",
                subtitle: String(format: Language.get("POS_AvailableStockFormat", alter: "المتوفر في الفرع: %d"), safeMaxGroups),
                imageURL: imageURL,
                sku: (item.accessory.sku?.isEmpty ?? true) ? nil : item.accessory.sku,
                barcode: (item.accessory.barcode?.isEmpty ?? true) ? nil : item.accessory.barcode,
                unitCost: item.unitPriceDisplay
            )

            let chips: [PPTactilePresetChip] = quantityPadChips(maxGroups: safeMaxGroups)

            let unitTitle = item.localizedGroupName.isEmpty ? Language.get("Units", alter: "وحدات") : item.localizedGroupName

            let config = PPTactileNumberPadConfig(
                title: Language.get("POS_EditCartQuantity", alter: "تعديل كمية السلة"),
                subtitle: item.accessory.name,
                mode: .quantity(unit: unitTitle, allowZero: true, maxLimit: max(1, safeMaxGroups)),
                initialValue: Double(item.quantity),
                referenceValue: Double(safeMaxGroups),
                referenceLabel: Language.get("POS_BranchAvailableStock", alter: "المتاح بالفرع"),
                showsVarianceTelemetry: false,
                specimen: specimen,
                customChips: chips,
                primaryActionTitle: Language.get("POS_ConfirmQuantity", alter: "تأكيد الكمية")
            )

            PPTactileNumberPadSheet(
                config: config,
                onCommit: { newQty in
                    let target = posSafeInt(newQty)
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    viewModel.updateQuantity(item, newQuantity: target)
                    quantityEditingItem = nil
                },
                onDismiss: {
                    quantityEditingItem = nil
                }
            )
        }
        .posRegisterSheet(isPresented: $showsCustomerPicker) {
            POSCustomerPickerSheet(
                currentSelected: viewModel.selectedCustomer,
                canCreateCustomer: session.hasPermission("pos.sell"),
                onSelect: { customer in
                    viewModel.selectedCustomer = customer
                    showsCustomerPicker = false
                },
                onDelete: { deleted in
                    if viewModel.selectedCustomer?.id == deleted.id {
                        viewModel.selectedCustomer = nil
                    }
                }
            )
        }
        .fullScreenCover(isPresented: $viewModel.showsCreditCheckout, onDismiss: { viewModel.presentCreditReceiptIfReady() }) {
            POSCreditCheckoutSheet(model: viewModel)
        }
        .sheet(isPresented: $showsCategoryLens) {
            POSCategoryLensSheet(viewModel: viewModel)
        }
        .posRegisterSheet(isPresented: $showsHistorySheet) {
            AdminPOSHistoryView(session: session) {
                showsHistorySheet = false
            }
        }
        .sheet(isPresented: $showsDeepLogInspector) {
            POSDeepLogInspectorView()
        }
        .posRegisterSheet(isPresented: $showsWholesaleInbox) {
            POSWholesaleRequestsSheet()
        }
        .sheet(isPresented: $showsItemPicker) {
            itemPickerSheet
        }
        .sheet(isPresented: $showsDiscountSheet) {
            POSDiscountSheet(
                subtotal: viewModel.cartSubtotal,
                currentDiscount: viewModel.appliedDiscount,
                currency: { formatCurrency($0) },
                onApply: { discount in
                    viewModel.applyDiscount(discount)
                    showsDiscountSheet = false
                },
                onRemove: {
                    viewModel.clearDiscount()
                    showsDiscountSheet = false
                },
                onDismiss: {
                    showsDiscountSheet = false
                }
            )
        }
        .sheet(isPresented: $showsDeliveryFeeSheet) {
            POSDeliveryFeeSheet(
                subtotal: viewModel.cartSubtotal,
                discountAmount: viewModel.discountAmount,
                currentFee: viewModel.deliveryFee,
                currency: { formatCurrency($0) },
                onApply: { fee in
                    viewModel.setDeliveryFee(fee)
                    showsDeliveryFeeSheet = false
                },
                onRemove: {
                    viewModel.clearDeliveryFee()
                    showsDeliveryFeeSheet = false
                },
                onDismiss: {
                    showsDeliveryFeeSheet = false
                }
            )
        }
        .background(scannerPushLink)
        .posRegisterSheet(isPresented: $showsReservedLivePets) {
            POSReservedLivePetsView(
                session: session,
                allAccessories: viewModel.allAccessories,
                onCompleteSale: { card in
                    showsReservedLivePets = false
                    if viewModel.selectedCustomer == nil && (!card.customerName.isEmpty || !card.customerPhone.isEmpty) {
                        viewModel.selectedCustomer = POSCustomerRecord(
                            id: card.customerPhone.isEmpty ? card.customerName : card.customerPhone,
                            source: card.customerSource.isEmpty ? "directory" : card.customerSource,
                            name: card.customerName,
                            phone: card.customerPhone
                        )
                    }
                    if let acc = viewModel.allAccessories.first(where: { $0.accessoryID == card.productID }) {
                        viewModel.addReservedUnitToCart(
                            accessory: acc,
                            unitID: card.unitID,
                            ringTag: card.ringTag,
                            agreedPrice: card.sellingPrice
                        )
                    }
                }
            )
        }
        .posRegisterSheet(isPresented: Binding(
            get: { unitPicker.isPresented },
            set: { if !$0 { unitPicker.close() } }
        )) {
            exactAnimalPickerSheet
        }
        .sheet(isPresented: Binding(
            get: { UIDevice.current.userInterfaceIdiom != .pad && variantPicker.isPresented },
            set: { if !$0 { variantPicker.close() } }
        ), onDismiss: completeVariantPickerHandoff) {
            variantPickerSheet
        }
        .posRegisterSheet(isPresented: Binding(
            get: { sellUnitPicker.isPresented },
            set: { if !$0 { sellUnitPicker.close() } }
        )) {
            sellUnitPickerSheet
        }
        .sheet(item: Binding(
            get: { viewModel.completedReceipt },
            set: { if $0 == nil { viewModel.acknowledgeCompletedReceipt() } }
        )) { receipt in
            POSCompletedReceiptSheet(receipt: receipt, notice: viewModel.receiptNotice, fromQuickSale: true)
        }
        .sheet(item: $viewModel.priceDiscrepancy) { discrepancy in
            let matchedItem = viewModel.cartItems.first(where: { $0.accessory.accessoryID == discrepancy.productID })
            POSPriceReconciliationSheet(
                discrepancy: discrepancy,
                cartItem: matchedItem,
                currentCartTotal: viewModel.cartTotal,
                onApplyAuthoritativePrice: {
                    viewModel.reconcilePrice(productID: discrepancy.productID, newPrice: discrepancy.authoritativePrice)
                },
                onRemoveItem: {
                    if let idx = viewModel.cartIndex(for: discrepancy.productID) {
                        viewModel.removeFromCart(viewModel.cartItems[idx])
                    }
                    viewModel.dismissPriceDiscrepancy()
                },
                onDismiss: {
                    viewModel.dismissPriceDiscrepancy()
                }
            )
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .onAppear {
            DispatchQueue.main.async {
                viewModel.startListening()
            }
        }
        .onDisappear {
            pendingVariantHandoff = nil
            viewModel.stopListening()
        }
        .onChange(of: viewModel.submitError) { error in
            guard let error = error, !error.isEmpty else { return }
            let isUnknownOutcome = error.contains("POS_SubmitOutcomeUnknown") ||
                                   error == Language.get("POS_SubmitOutcomeUnknown", alter: nil) ||
                                   error.contains("لم يتأكد اكتمال البيع") ||
                                   error.contains("not confirmed")
            if isUnknownOutcome {
                PPAlertHelper.showConfirmation(
                    in: nil,
                    title: Language.get("POS_UnconfirmedSaleTitle", alter: "بيع غير مؤكد"),
                    subtitle: error,
                    confirmButton: Language.get("POS_History_Title", alter: "سجل المبيعات"),
                    cancelButton: Language.get("OK", alter: "حسنًا"),
                    icon: nil,
                    confirmBlock: { _, _ in
                        showsHistorySheet = true
                        Task { @MainActor in viewModel.submitError = nil }
                    },
                    cancelBlock: {
                        Task { @MainActor in viewModel.submitError = nil }
                    }
                )
            } else {
                PPAlertHelper.showError(
                    in: nil,
                    title: Language.get("Error", alter: "خطأ"),
                    subtitle: error
                ) {
                    // PPAlertHelper's completion is not main-actor isolated.
                    Task { @MainActor in viewModel.submitError = nil }
                }
            }
        }
        .onChange(of: viewModel.unconfirmedSaleNotice) { notice in
            guard let notice = notice, !notice.isEmpty else { return }
            PPAlertHelper.showConfirmation(
                in: nil,
                title: Language.get("POS_UnconfirmedSaleTitle", alter: "بيع غير مؤكد"),
                subtitle: notice,
                confirmButton: Language.get("POS_History_Title", alter: "سجل المبيعات"),
                cancelButton: Language.get("OK", alter: "حسنًا"),
                icon: nil,
                confirmBlock: { _, _ in
                    showsHistorySheet = true
                    Task { @MainActor in viewModel.acknowledgeUnconfirmedSaleNotice() }
                },
                cancelBlock: {
                    Task { @MainActor in viewModel.acknowledgeUnconfirmedSaleNotice() }
                }
            )
        }
        .onChange(of: viewModel.showWholesaleReconciliationAlert) { isPresented in
            guard isPresented else { return }
            PPAlertHelper.showConfirmation(
                in: nil,
                title: Language.get("POS_Wholesale_Unavailable_Title", alter: "البيع بالجملة غير متاح لبعض الأصناف"),
                subtitle: viewModel.wholesaleUnavailableAlertMessage,
                confirmButton: Language.get("POS_Remove_Unavailable_Items", alter: "إزالة الأصناف غير المتاحة ومتابعة الجملة"),
                cancelButton: Language.get("POS_Stay_In_Retail", alter: "البقاء في نمط التجزئة"),
                icon: UIImage(systemName: "exclamationmark.triangle.fill"),
                confirmBlock: { _, didConfirm in
                    if didConfirm {
                        viewModel.confirmSwitchToWholesale(removeUnavailable: true)
                    } else {
                        viewModel.showWholesaleReconciliationAlert = false
                    }
                },
                cancelBlock: {
                    viewModel.showWholesaleReconciliationAlert = false
                }
            )
        }
    }

    private var scannerPushLink: some View {
        NavigationLink(
            destination: POSBarcodeScannerScreen(
                onResult: { code in
                    let normalized = code.trimmingCharacters(in: .whitespacesAndNewlines)
                    isShowingScanner = false
                    guard !normalized.isEmpty else { return }
                    viewModel.catalogSearchText = normalized
                    lastScannedCode = normalized

                    // A scan is a resolution, not a search. Exact-match first and
                    // act on the outcome; only fall back to letting the operator
                    // pick from the filtered grid when the code is genuinely
                    // ambiguous or unknown.
                    switch viewModel.resolveScannedCode(normalized) {
                    case .resolved(let product, let matchedGroup):
                        scanAmbiguousMatches = []
                        let hasOptions = viewModel.hasVariantOptions(for: product)
                        let formatKey = hasOptions ? "POS_Scanner_Resolved_Options_Format" : "POS_Scanner_Resolved_Format"
                        let fallbackFormat = hasOptions ? "تم العثور على خيارات %@. حدد الخيار المطلوب" : "تم تحديد %@"
                        UIAccessibility.post(
                            notification: .announcement,
                            argument: String(
                                format: Language.get(formatKey, alter: fallbackFormat),
                                product.name
                            )
                        )
                        commitScannedSelection(product, matchedGroup: matchedGroup)
                    case .ambiguous(let matches):
                        // Never auto-pick. Two products sharing a code is a data
                        // problem the operator has to settle, and guessing would
                        // deduct the wrong stock.
                        scanAmbiguousMatches = matches
                        UIAccessibility.post(
                            notification: .announcement,
                            argument: Language.get(
                                "POS_Scanner_Ambiguous",
                                alter: "الرمز مرتبط بأكثر من منتج. اختر المنتج الصحيح."
                            )
                        )
                    case .notFound:
                        scanAmbiguousMatches = []
                        UIAccessibility.post(
                            notification: .announcement,
                            argument: String(
                                format: Language.get("POS_Scanner_Detected_Format", alter: "تم التقاط الرمز %@"),
                                normalized
                            )
                        )
                    }
                },
                onCancel: {
                    isShowingScanner = false
                }
            )
            .navigationBarHidden(true),
            isActive: $isShowingScanner
        ) {
            EmptyView()
        }
        .hidden()
        .accessibilityHidden(true)
    }

    // MARK: - Command Deck

    private var usesExpandedHeaderLayout: Bool {
        dynamicTypeSize >= .xxxLarge
    }

    // Neutral rules and search fill from the approved POS study; the shared
    // surface border is rose-tinted and is deliberately not used in this header.
    private var commandSeparator: Color {
        colorScheme == .dark
            ? Color(red: 65 / 255, green: 66 / 255, blue: 73 / 255)
            : Color(red: 228 / 255, green: 229 / 255, blue: 233 / 255)
    }

    private var commandSearchBackground: Color {
        colorScheme == .dark
            ? Color(red: 24 / 255, green: 26 / 255, blue: 29 / 255)
            : Color(red: 246 / 255, green: 247 / 255, blue: 249 / 255)
    }

    private var commandPaper: Color {
        colorScheme == .dark ? Color(red: 32 / 255, green: 34 / 255, blue: 38 / 255) : .white
    }

    private var commandInk: Color {
        colorScheme == .dark
            ? Color(red: 243 / 255, green: 242 / 255, blue: 244 / 255)
            : Color(red: 39 / 255, green: 39 / 255, blue: 45 / 255)
    }

    private var commandMuted: Color {
        colorScheme == .dark
            ? Color(red: 176 / 255, green: 175 / 255, blue: 185 / 255)
            : Color(red: 104 / 255, green: 104 / 255, blue: 112 / 255)
    }

    private var commandAccent: Color {
        colorScheme == .dark
            ? Color(red: 255 / 255, green: 128 / 255, blue: 166 / 255)
            : Color(red: 191 / 255, green: 32 / 255, blue: 83 / 255)
    }

    private var commandFieldLabelFont: Font {
        PPBrandFont.regular(14, relativeTo: .caption)
    }

    private var commandFieldValueFont: Font {
        PPBrandFont.medium(17, relativeTo: .body)
    }

    private var commandRule: some View {
        Rectangle().fill(commandSeparator).frame(height: AdminStroke.thin)
            .accessibilityHidden(true)
    }

    private var contextDisclosureAnimation: Animation? {
        reduceMotion ? nil : .interactiveSpring(response: 0.38, dampingFraction: 1)
    }

    /// Separate the transaction controls from the product workspace.
    private var commandCatalogSeparator: some View {
        Rectangle()
            .fill(commandSeparator)
            .frame(height: 1)
        .opacity(isTransactionContextCollapsed ? 0 : 1)
        .frame(height: isTransactionContextCollapsed ? 0 : 1, alignment: .top)
        .clipped()
        .animation(contextDisclosureAnimation, value: isTransactionContextCollapsed)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // Keep the grid mounted at its normal width so the same shelf and scroll
    // position return when the cashier closes the option comparison.
    private func registerCatalog(width: CGFloat, height: CGFloat, padCounter: Bool) -> some View {
        ZStack {
            VStack(spacing: 0) {
                if padCounter {
                    padCatalogControls(availableHeight: height)
                } else {
                    commandDeck(availableWidth: width, availableHeight: height)
                }

                if (viewModel.selectedPaymentMethod == "credit" && (viewModel.creditRecovery != nil || viewModel.creditRecoveryError != nil))
                    || (viewModel.creditRecovery != nil && viewModel.creditRecovery?.approvalRequestJSON == nil) {
                    let isApprovalRequired = viewModel.creditRecovery?.approvalRequestJSON != nil
                    Button { viewModel.showsCreditCheckout = true } label: {
                        Label(
                            Language.get(isApprovalRequired ? "POS_Credit_ApprovalRequiredTitle" : "POS_Credit_RecoveryTitle", alter: nil),
                            systemImage: isApprovalRequired ? "person.crop.circle.badge.checkmark" : "arrow.triangle.2.circlepath"
                        )
                        .font(AdminType.calloutBold).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.horizontal, 16)
                    }
                    .disabled(viewModel.isCheckoutBusy)
                    .accessibilityIdentifier("pos.credit.recovery")
                }

                if padCounter { commandRule } else { commandCatalogSeparator }

                // `catalogGrid` owns its own empty presentation, and
                // `commandStatusView` owns the loading/error banners, so the
                // catalog has exactly one empty-state source of truth here.
                catalogGrid(width: width, padCounter: padCounter)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(showsInlineVariants ? 0 : 1)
            .disabled(showsInlineVariants)
            .allowsHitTesting(!showsInlineVariants)
            .accessibilityHidden(showsInlineVariants)

            if showsInlineVariants {
                HStack(spacing: 0) {
                    if padCounter && width >= 640 && dynamicTypeSize < .xxLarge {
                        variantCatalogContext
                            .frame(width: min(336, width * 0.40))
                        Divider().accessibilityHidden(true)
                    }
                    variantPickerSheet
                        .accessibilityAction(.escape) { variantPicker.close() }
                }
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
            }
        }
    }

    private var variantCatalogContext: some View {
        let selectedID = "family:\(variantPicker.familyId ?? "")"
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(viewModel.catalogDisplayItems) { item in
                        HStack(spacing: 10) {
                            POSCatalogThumbnail(accessory: item.primaryAccessory, contentMode: .fit)
                                .frame(width: 48, height: 48)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.primaryAccessory.name)
                                    .font(AdminType.subheadlineBold)
                                    .foregroundStyle(commandInk)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(viewModel.priceText(for: item, currency: { formatCurrency($0) }))
                                    .font(AdminType.footnote)
                                    .monospacedDigit()
                                    .foregroundStyle(commandMuted)
                                    .environment(\.layoutDirection, .leftToRight)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(10)
                        .background(item.id == selectedID ? AdminSurface.primarySoft : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .id(item.id)
                    }
                }
                .padding(12)
            }
            .background(commandPaper)
            .accessibilityHidden(true)
            .onAppear { proxy.scrollTo(selectedID, anchor: .center) }
        }
    }

    private func padRegisterHeader(width: CGFloat) -> some View {
        HStack(spacing: 12) {
            backButton
            branchContextButton
                .frame(maxWidth: .infinity, alignment: .leading)
            sellTypeMenuButton
                .frame(width: min(184, width * 0.195))
            reservationsButton
                .fixedSize(horizontal: true, vertical: false)
            Divider().frame(height: 28).accessibilityHidden(true)
            customerBarView
                .frame(width: min(298, width * 0.255), alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(commandPaper)
        .overlay(alignment: .bottom) { commandRule }
        .accessibilityElement(children: .contain)
    }

    private func padCatalogControls(availableHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            omniSearchAndFilterBar(padCounter: true)
            if !isSearchFocused && trimmedCatalogQuery.isEmpty {
                // At rest, avoid rescanning the catalog for counts on every cart edit.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 20) {
                        ForEach(POSCatalogFilter.allCases) { filter in
                            let selected = filter == viewModel.catalogFilter
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                withAnimation(contextDisclosureAnimation) { viewModel.catalogFilter = filter }
                            } label: {
                                Text(Language.get(filter.titleKey, alter: filter.fallbackTitle))
                                    .font(AdminType.subheadlineBold)
                                    .foregroundStyle(selected ? commandAccent : commandMuted)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .overlay(alignment: .bottom) {
                                        if selected { Capsule().fill(commandAccent).frame(height: 3) }
                                    }
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Language.get("POS_CatalogFilterRail", alter: nil))
            }
            if scanAmbiguousMatches.isEmpty {
                commandStatusView
            } else {
                // Ambiguous codes can resolve to an arbitrarily long list.
                ScrollView(.vertical) {
                    commandStatusView
                }
                .frame(height: min(200, max(100, availableHeight * 0.26)))
                .posScrollDismissesKeyboardCompat()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, isSearchFocused || !trimmedCatalogQuery.isEmpty ? 10 : 0)
        .background(commandPaper)
        .zIndex(10)
    }

    private func commandDeck(availableWidth: CGFloat, availableHeight: CGFloat) -> some View {
        Group {
            if usesExpandedHeaderLayout {
                // Preserve catalog space while allowing every command to remain
                // reachable with accessibility text or long customer/branch names.
                ScrollView(.vertical, showsIndicators: true) {
                    commandDeckContent(availableWidth: availableWidth)
                }
                .frame(height: min(360, availableHeight * 0.48))
            } else {
                commandDeckContent(availableWidth: availableWidth)
            }
        }
        .background(commandPaper)
        .animation(contextDisclosureAnimation, value: isTransactionContextCollapsed)
        .zIndex(10)
        .disabled(viewModel.isCheckoutBusy)
    }

    private var hidesContext: Bool { isTransactionContextCollapsed || isSearchFocused }

    private func commandDeckContent(availableWidth: CGFloat) -> some View {
        VStack(spacing: 0) {
            if !isSearchFocused {
                commandHeaderView
                    .frame(maxWidth: .infinity)
                    .background(commandPaper)
                    .zIndex(2)
            }
            VStack(spacing: 0) {
                transactionContextView(availableWidth: availableWidth - 32)
                    .fixedSize(horizontal: false, vertical: true)
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(
                                key: POSTransactionContextHeightKey.self,
                                value: proxy.size.height
                            )
                        }
                    }
                    .opacity(hidesContext ? 0 : 1)
                    .frame(height: hidesContext ? 0 : transactionContextHeight, alignment: .top)
                    .clipped()
                    .allowsHitTesting(!hidesContext)
                    .accessibilityHidden(hidesContext)
                    .padding(.bottom, hidesContext ? 0 : 4)
                    .onPreferenceChange(POSTransactionContextHeightKey.self) { height in
                        guard height > 0, abs(height - (transactionContextHeight ?? 0)) > 0.5 else { return }
                        DispatchQueue.main.async {
                            var transaction = Transaction()
                            transaction.disablesAnimations = true
                            withTransaction(transaction) { transactionContextHeight = height }
                        }
                    }
                    .zIndex(1)
                omniSearchAndFilterBar()
                    .padding(.top, isSearchFocused ? 6 : 4)
                    .padding(.bottom, isSearchFocused ? 12 : 14)
                    .zIndex(1)
                commandStatusView
            }
            .padding(.horizontal, 16)
        }
    }

    private var commandHeaderView: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.xs) {
            HStack(alignment: .center, spacing: 5) {
                backButton
                branchContextButton
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !usesExpandedHeaderLayout {
                    reservationsButton
                }
            }
            if usesExpandedHeaderLayout {
                reservationsButton
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.bottom, 2)
        .padding(.horizontal, 16)
    }

    private var backButton: some View {
        Button {
            dismissKeyboard()
            // A committed sale must reach its receipt/recovery state before leaving.
            guard !viewModel.isCheckoutBusy else {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                return
            }
            if let onDismiss {
                onDismiss()
            } else {
                dismiss()
            }
        } label: {
            Image(systemName: Language.isRTL() ? "chevron.right" : "chevron.left")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(commandInk)
                .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                .contentShape(Rectangle())
        }
        .buttonStyle(POSVariantPressStyle())
        .accessibilityLabel(Language.get("Back", alter: nil))
        .accessibilityIdentifier("admin.pos.header.back")
    }

    private var branchContextButton: some View {
        Button {
            dismissKeyboard()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            pendingBranchID = nil
            isBranchPickerVisible = true
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(Language.get("POS_Header_Title", alter: nil))
                    .font(PPBrandFont.bold(Language.isRTL() ? 25 : 22, relativeTo: .title2))
                    .tracking(Language.isRTL() ? 0 : -0.5)
                    .foregroundStyle(commandInk)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    if branchStore.activeBranch != nil {
                        Circle()
                            .fill(colorScheme == .dark
                                  ? Color(red: 128 / 255, green: 215 / 255, blue: 174 / 255)
                                  : Color(red: 38 / 255, green: 118 / 255, blue: 84 / 255))
                            .frame(width: 5, height: 5)
                            .accessibilityHidden(true)
                    }
                    Text(branchDisplayName)
                        .font(PPBrandFont.regular(Language.isRTL() ? 15 : 13, relativeTo: .caption))
                        .fixedSize(horizontal: false, vertical: true)
                    if !branchDisplayCode.isEmpty {
                        Text(verbatim: branchDisplayCode.normalizedEnglishDigits)
                            .font(PPBrandFont.medium(Language.isRTL() ? 12 : 11, relativeTo: .caption2))
                            .environment(\.layoutDirection, .leftToRight)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if branchStore.canSwitchBranch {
                        POSHeaderIcon(.down, size: 12)
                    }
                }
                .foregroundStyle(commandMuted)
            }
            .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.minimum, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(POSVariantPressStyle())
        .accessibilityLabel("\(Language.get("POS_Header_Title", alter: nil)), \(Language.get("POS_Header_Branch", alter: nil))")
        .accessibilityValue(branchDisplayCode.isEmpty ? branchDisplayName : "\(branchDisplayName), \(branchDisplayCode)")
        .disabled(!branchStore.canSwitchBranch)
        .accessibilityHint(Language.get(branchStore.canSwitchBranch ? "POS_Header_BranchHint" : "BranchContext_SingleBranch_Hint", alter: nil))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("admin.pos.header.branch")
    }

    private var branchDisplayName: String {
        let name = branchStore.currentBranchDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? Language.get("BranchContext_SelectBranch_Prompt", alter: nil) : name
    }

    private var branchDisplayCode: String {
        branchStore.activeBranch?.code.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var reservationsButton: some View {
        Button {
            dismissKeyboard()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            showsReservedLivePets = true
        } label: {
            HStack(spacing: 5) {
                POSHeaderIcon(.reservation, size: 20)
                    .environment(\.layoutDirection, .leftToRight)
                Text(Language.get("POS_Header_Reservations", alter: nil))
                    .font(commandFieldLabelFont)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(commandAccent)
            .padding(.horizontal, 8)
            .frame(minWidth: 60, minHeight: AdminTouchTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(POSVariantPressStyle())
        .accessibilityLabel(Language.get("POS_ReservedLivePets_Button", alter: nil))
        .accessibilityIdentifier("admin.pos.header.reservations")
    }

    // MARK: - Transaction Context

    private func transactionContextView(availableWidth: CGFloat) -> some View {
        Group {
            if usesExpandedHeaderLayout {
                VStack(alignment: .leading, spacing: 0) {
                    customerBarView
                        .padding(.leading, 12)
                    commandRule
                    sellTypeMenuButton
                }
            } else {
                HStack(spacing: 0) {
                    customerBarView
                        .padding(.leading, 12)
                        .padding(.trailing, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    sellTypeMenuButton
                        .padding(.leading, 12)
                        .frame(width: max(83, availableWidth / 2.55), alignment: .leading)
                        .overlay(alignment: .leading) {
                            // Anchor to the actual field boundary, before its text inset in RTL and LTR.
                            Rectangle().fill(commandSeparator)
                                .frame(width: AdminStroke.thin)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                }
            }
        }
    }

    private var sellTypeMenuButton: some View {
        Menu {
            ForEach(POSSalesChannel.allCases) { channel in
                Button {
                    dismissKeyboard()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.requestSalesChannelChange(channel)
                } label: {
                    if viewModel.salesChannel == channel {
                        Label(channel.title, systemImage: "checkmark")
                    } else {
                        Label(channel.title, systemImage: channel.symbol)
                    }
                }
                .disabled(channel == .wholesale && !viewModel.canSellWholesale)
            }
            if viewModel.canSellWholesale {
                Divider()
                Button {
                    dismissKeyboard()
                    showsWholesaleInbox = true
                } label: {
                    Label(
                        Language.isRTL() ? "طلبات الجملة الواردة" : "Incoming wholesale requests",
                        systemImage: "shippingbox.and.arrow.backward"
                    )
                }
                .accessibilityIdentifier("admin.pos.wholesale.requests")
            }
        } label: {
            HStack(spacing: AdminSpacing.sm) {
                Image(systemName: viewModel.salesChannel.symbol)
                    .foregroundStyle(commandMuted)
                    .accessibilityHidden(true)
                Text(viewModel.salesChannel.title)
                    .font(commandFieldValueFont)
                    .foregroundStyle(commandInk)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 5)
                POSHeaderIcon(.down, size: 14)
                    .foregroundStyle(commandInk)
            }
            .padding(.vertical, 2)
            .frame(minWidth: AdminTouchTarget.minimum, minHeight: AdminTouchTarget.minimum, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(POSVariantPressStyle())
        .accessibilityLabel(Language.get("POS_Header_SaleType", alter: nil))
        .accessibilityValue(viewModel.salesChannel.title)
        .accessibilityHint(Language.get("POS_SalesChannel_Hint", alter: nil))
        .accessibilityIdentifier("admin.pos.header.saleType")
    }

    private var customerBarView: some View {
        HStack(spacing: 0) {
            Button {
                dismissKeyboard()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showsCustomerPicker = true
            } label: {
                HStack(spacing: AdminSpacing.sm) {
                    Image(systemName: viewModel.selectedCustomer == nil ? "person.badge.plus" : "person.crop.circle.fill")
                        .font(.system(size: 18, weight: .medium))
                        .frame(width: 22, alignment: .center)
                        .foregroundStyle(commandAccent)
                        .accessibilityHidden(true)
                    Text(viewModel.selectedCustomer?.name ?? Language.get("POS_Header_AddCustomer", alter: nil))
                        .font(viewModel.selectedCustomer == nil ? commandFieldValueFont : PPBrandFont.bold(17, relativeTo: .body))
                        .foregroundStyle(commandAccent)
                        .multilineTextAlignment(.leading)
                        .lineLimit(usesExpandedHeaderLayout ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: AdminSpacing.xs)
                }
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.minimum, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(POSVariantPressStyle())
            .accessibilityLabel(customerAccessibilityLabel)
            .accessibilityHint(Language.get("POS_Customer_SelectHint", alter: nil))
            .accessibilityIdentifier("admin.pos.header.customer")

            if viewModel.selectedCustomer != nil {
                Button {
                    dismissKeyboard()
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(reduceMotion ? nil : AdminAnimation.fast) {
                        viewModel.clearSelectedCustomer()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(.caption, design: .default).weight(.semibold))
                        .foregroundStyle(commandMuted)
                        .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(POSVariantPressStyle())
                .accessibilityLabel(Language.get("POS_Customer_Remove", alter: nil))
                .accessibilityHint(Language.get("POS_Customer_RemoveHint", alter: nil))
                .accessibilityIdentifier("admin.pos.header.removeCustomer")
            }
        }
    }

    private var customerAccessibilityLabel: String {
        guard let customer = viewModel.selectedCustomer else {
            return Language.get("POS_Customer_SelectOrAdd", alter: nil)
        }
        return "\(Language.get("POS_Customer_Change", alter: nil)): \(customer.name), \(customer.phone)"
    }

    // MARK: - Catalog Command

    private var trimmedCatalogQuery: String {
        viewModel.catalogSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isProgressiveSearchEngaged: Bool {
        isSearchFocused || !trimmedCatalogQuery.isEmpty || viewModel.catalogFilter != .all
    }

    private func omniSearchAndFilterBar(padCounter: Bool = false) -> some View {
        let query = trimmedCatalogQuery
        let engaged = padCounter ? (isSearchFocused || !query.isEmpty) : isProgressiveSearchEngaged
        let facetCounts = engaged ? viewModel.progressiveDisplayCounts(for: query) : [:]
        let quickHits: [POSCatalogDisplayItem] = (isSearchFocused && !query.isEmpty)
            ? Array(viewModel.buildCatalogDisplayItems(for: viewModel.catalogFilter, rawQuery: query).prefix(6))
            : []

        return VStack(alignment: .leading, spacing: 10) {
            searchAndScanView

            if engaged {
                progressiveSearchTray(
                    query: query,
                    facetCounts: facetCounts,
                    quickHits: quickHits
                )
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(contextDisclosureAnimation, value: isProgressiveSearchEngaged)
        .animation(contextDisclosureAnimation, value: query.isEmpty)
        .onChange(of: viewModel.catalogSearchText) { value in
            if let lastScannedCode, value != lastScannedCode {
                self.lastScannedCode = nil
            }
        }
    }

    @ViewBuilder
    private func progressiveSearchTray(
        query: String,
        facetCounts: [POSCatalogFilter: Int],
        quickHits: [POSCatalogDisplayItem]
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // 1. Progressive category narrowing chips with live result counts
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(POSCatalogFilter.allCases) { filter in
                        progressiveCategoryChip(
                            filter: filter,
                            count: facetCounts[filter, default: 0],
                            isQueryActive: !query.isEmpty
                        )
                    }
                }
                .padding(.vertical, 1)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Language.get("POS_CatalogFilterRail", alter: "فلاتر الكتالوج"))

            // 2. Context-aware progressive row: recent history / instant quick hits / cross-category recovery
            if isSearchFocused && query.isEmpty && !viewModel.recentSearchQueries.isEmpty {
                progressiveRecentSearchesRow
            } else if !query.isEmpty {
                let currentCount = facetCounts[viewModel.catalogFilter, default: 0]
                let allCount = facetCounts[.all, default: 0]
                if currentCount == 0 && viewModel.catalogFilter != .all && allCount > 0 {
                    progressiveScopeRecoveryButton(allCount: allCount)
                } else if isSearchFocused && !quickHits.isEmpty {
                    progressiveQuickHitsStrip(quickHits, totalMatches: currentCount)
                }
            }
        }
        .accessibilityIdentifier("admin.pos.search.progressiveTray")
    }

    private func progressiveCategoryChip(
        filter: POSCatalogFilter,
        count: Int,
        isQueryActive: Bool
    ) -> some View {
        let selected = viewModel.catalogFilter == filter
        let dimmed = isQueryActive && count == 0 && !selected

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            if reduceMotion {
                viewModel.catalogFilter = filter
            } else {
                withAnimation(AdminAnimation.fast) {
                    viewModel.catalogFilter = filter
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: filter.symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(Language.get(filter.titleKey, alter: filter.fallbackTitle))
                    .font(PPBrandFont.medium(13, relativeTo: .caption))
                    .lineLimit(1)
                Text("\(count)".normalizedEnglishDigits)
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(
                        (selected ? filter.accentColor.opacity(0.18) : commandSeparator.opacity(0.75)),
                        in: Capsule()
                    )
            }
            .foregroundStyle(selected ? filter.accentColor : commandInk)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .frame(minHeight: AdminTouchTarget.minimum)
            .background(
                selected ? filter.accentColor.opacity(0.12) : commandSearchBackground,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        selected ? filter.accentColor.opacity(0.55) : commandSeparator,
                        lineWidth: selected ? 1.25 : AdminStroke.thin
                    )
            )
            .opacity(dimmed ? 0.52 : 1.0)
            .contentShape(Capsule())
        }
        .buttonStyle(POSVariantPressStyle())
        .accessibilityLabel("\(Language.get(filter.titleKey, alter: filter.fallbackTitle)), \(count)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("admin.pos.search.filter.\(filter.rawValue)")
    }

    private var progressiveRecentSearchesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                HStack(spacing: 4) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                    Text(Language.get("POS_Search_RecentTitle", alter: "عمليات بحث أخيرة"))
                        .font(PPBrandFont.medium(12, relativeTo: .caption2))
                }
                .foregroundStyle(commandMuted)
                .padding(.trailing, 2)

                ForEach(viewModel.recentSearchQueries, id: \.self) { recent in
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        viewModel.catalogSearchText = recent
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(commandMuted)
                            Text(recent)
                                .font(PPBrandFont.medium(13, relativeTo: .caption))
                                .foregroundStyle(commandInk)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(minHeight: AdminTouchTarget.minimum)
                        .background(commandSearchBackground, in: Capsule())
                        .overlay(
                            Capsule().strokeBorder(commandSeparator, lineWidth: AdminStroke.thin)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(POSVariantPressStyle())
                }

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.clearSearchHistory()
                } label: {
                    Text(Language.get("POS_Search_ClearHistory", alter: "مسح السجل"))
                        .font(PPBrandFont.medium(12, relativeTo: .caption2))
                        .foregroundStyle(commandAccent)
                        .padding(.horizontal, 8)
                        .frame(minHeight: AdminTouchTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(POSVariantPressStyle())
            }
        }
    }

    private func progressiveScopeRecoveryButton(allCount: Int) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            if reduceMotion {
                viewModel.catalogFilter = .all
            } else {
                withAnimation(AdminAnimation.fast) {
                    viewModel.catalogFilter = .all
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "scope")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(commandAccent)
                Text(
                    String(
                        format: Language.get("POS_Search_SearchAllScopeFormat", alter: "ابحث في كل المنتجات (%ld)"),
                        allCount
                    )
                )
                .font(PPBrandFont.medium(13.5, relativeTo: .caption))
                .foregroundStyle(commandInk)
                .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.forward")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(commandAccent)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: AdminTouchTarget.minimum)
            .background(commandAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(commandAccent.opacity(0.32), lineWidth: AdminStroke.thin)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(POSVariantPressStyle())
        .accessibilityIdentifier("admin.pos.search.expandScope")
    }

    private func progressiveQuickHitsStrip(_ items: [POSCatalogDisplayItem], totalMatches: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(commandAccent)
                Text(Language.get("POS_Search_QuickMatches", alter: "نتائج فورية"))
                    .font(PPBrandFont.medium(12, relativeTo: .caption2))
                    .foregroundStyle(commandMuted)
                Spacer(minLength: 4)
                Text(
                    String(
                        format: Language.get("POS_Search_ProgressiveCount_Format", alter: "%ld مطابقة"),
                        totalMatches
                    )
                )
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(commandAccent)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(items) { item in
                        progressiveQuickHitPill(item)
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    private func progressiveQuickHitPill(_ item: POSCatalogDisplayItem) -> some View {
        let accessory = item.primaryAccessory
        let priceLabel = viewModel.priceText(for: item, currency: { formatCurrency($0) })
        let quantities = viewModel.catalogQuantities(for: item)
        let inCart = quantities.count
        let stock = max(0, item.totalBranchStock - quantities.baseUnits)

        return Button {
            viewModel.recordSearchHistory(trimmedCatalogQuery)
            handleCatalogItemTap(item, from: .zero)
        } label: {
            HStack(spacing: 8) {
                POSCatalogThumbnail(accessory: accessory)
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(accessory.name)
                            .font(PPBrandFont.medium(13, relativeTo: .caption))
                            .foregroundStyle(commandInk)
                            .lineLimit(1)
                        if item.isFamily {
                            Text(
                                String(
                                    format: Language.get("POS_Search_VariantsCount_Format", alter: "%ld خيارات"),
                                    item.members.count
                                )
                            )
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(commandAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(commandAccent.opacity(0.12), in: Capsule())
                        }
                    }

                    HStack(spacing: 6) {
                        Text(priceLabel)
                            .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(commandAccent)
                            .lineLimit(1)
                        if !item.isFamily {
                            Text(
                                stock > 0
                                    ? String(format: Language.get("POS_RemainingStockFormat", alter: "المتبقي: %d"), stock)
                                    : Language.get("POS_OutOfStock", alter: "نفد المخزون")
                            )
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(stock > 0 ? commandMuted : Color(uiColor: .ppError))
                            .lineLimit(1)
                        }
                    }
                }
                .frame(maxWidth: 185, alignment: .leading)

                Image(systemName: item.isFamily || accessory.pos_isIndividuallyTrackedLivePet ? "chevron.forward.circle.fill" : "plus.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(commandAccent)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(minHeight: AdminTouchTarget.minimum)
            .background(commandSearchBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(inCart > 0 ? commandAccent.opacity(0.5) : commandSeparator, lineWidth: AdminStroke.thin)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(POSVariantPressStyle())
        .accessibilityLabel("\(accessory.name), \(priceLabel)")
    }

    private var searchAndScanView: some View {
        Group {
            if usesExpandedHeaderLayout {
                VStack(spacing: 0) {
                    catalogSearchField
                    commandRule
                    HStack(spacing: 0) {
                        filterTriggerButton
                            .frame(maxWidth: .infinity)
                        searchControlDivider
                        scanButton
                            .frame(maxWidth: .infinity)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    catalogSearchField
                        .layoutPriority(1)
                    searchControlDivider
                    filterTriggerButton
                    searchControlDivider
                    scanButton
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background(commandSearchBackground, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(isSearchFocused ? commandAccent : commandSeparator, lineWidth: AdminStroke.thin)
        )
    }

    private var catalogSearchField: some View {
        HStack(spacing: 8) {
            POSHeaderIcon(.search, size: 18)
                .foregroundStyle(isSearchFocused ? commandAccent : commandMuted)
                .scaleEffect(isSearchFocused && !reduceMotion ? 1.06 : 1.0)
                .animation(contextDisclosureAnimation, value: isSearchFocused)
            TextField(searchPrompt, text: $viewModel.catalogSearchText,
                      prompt: Text(""))
                .font(Language.isRTL() ? PPBrandFont.regular(18, relativeTo: .body) : .system(size: commandEnglishSearchSize))
                .multilineTextAlignment(.leading)
                .foregroundStyle(commandInk)
                .focused($isSearchFocused)
                .submitLabel(.search)
                .onSubmit { handleSearchSubmit() }
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .frame(minHeight: AdminTouchTarget.minimum)
                .overlay(alignment: .leading) {
                    if viewModel.catalogSearchText.isEmpty {
                        Text(searchPrompt)
                            .font(Language.isRTL() ? PPBrandFont.regular(18, relativeTo: .body) : .system(size: commandEnglishSearchSize))
                            .foregroundStyle(commandMuted)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
                .accessibilityLabel(Language.get("POS_Header_SearchPrompt", alter: nil))
                .accessibilityIdentifier("admin.pos.header.search")
            if !viewModel.catalogSearchText.isEmpty {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    viewModel.catalogSearchText = ""
                    lastScannedCode = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(.body, design: .default))
                        .foregroundStyle(commandMuted)
                        .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(POSVariantPressStyle())
                .accessibilityLabel(Language.get("POS_Search_Clear", alter: nil))
            }
            if isSearchFocused {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    dismissKeyboard()
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(commandAccent)
                        .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(POSVariantPressStyle())
                .accessibilityLabel(Language.get("Dismiss_Keyboard", alter: "إخفاء لوحة المفاتيح"))
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, (viewModel.catalogSearchText.isEmpty && !isSearchFocused) ? 12 : 4)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, minHeight: 48)
    }

    private var searchControlDivider: some View {
        Rectangle()
            .fill(commandSeparator)
            .frame(width: AdminStroke.thin, height: 40)
            .padding(.vertical, 8)
            .accessibilityHidden(true)
    }

    private var scanButton: some View {
        Button {
            dismissKeyboard()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            isShowingScanner = true
        } label: {
            POSHeaderIcon(.scan, size: 22)
            .foregroundStyle(commandAccent)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minWidth: 48, maxWidth: usesExpandedHeaderLayout ? .infinity : nil, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(POSVariantPressStyle())
        .accessibilityLabel(Language.get("POS_Scan_Barcode", alter: nil))
        .accessibilityHint(Language.get("POS_Scan_Barcode_Hint", alter: nil))
        .accessibilityIdentifier("admin.pos.header.scan")
    }

    private var searchPrompt: String {
        if viewModel.catalogFilter == .all {
            return Language.get("POS_Header_SearchPrompt", alter: nil)
        }
        let category = Language.get(viewModel.catalogFilter.titleKey, alter: viewModel.catalogFilter.fallbackTitle)
        return String(format: Language.get("POS_Search_Category_Format", alter: nil), category)
    }

    private var filterTriggerButton: some View {
        Button {
            dismissKeyboard()
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            showsCategoryLens = true
        } label: {
            POSHeaderIcon(.filter, size: 19)
                .foregroundStyle(viewModel.catalogFilter == .all ? commandMuted : commandAccent)
                .frame(minWidth: 46, minHeight: 48)
                .overlay(alignment: .topTrailing) {
                    if viewModel.catalogFilter != .all {
                        Circle().fill(commandAccent).frame(width: 6, height: 6)
                            .padding(7).accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(POSVariantPressStyle())
        .accessibilityLabel(Language.get("POS_FilterButton", alter: nil))
        .accessibilityValue(Language.get(viewModel.catalogFilter.titleKey, alter: viewModel.catalogFilter.fallbackTitle))
        .accessibilityHint(Language.get("POS_CategoryLens_Hint", alter: nil))
        .accessibilityIdentifier("admin.pos.header.filter")
    }

    @ViewBuilder
    private var commandStatusView: some View {
        if !scanAmbiguousMatches.isEmpty {
            // A scanned code matched more than one sellable product. The operator
            // picks; nothing is added on their behalf.
            VStack(alignment: .leading, spacing: AdminSpacing.xs) {
                HStack(spacing: AdminSpacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(AdminSurface.amber)
                    Text(Language.get(
                        "POS_Scanner_Ambiguous",
                        alter: "الرمز مرتبط بأكثر من منتج. اختر المنتج الصحيح."
                    ))
                    .font(AdminType.caption)
                    .foregroundColor(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button {
                        scanAmbiguousMatches = []
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(AdminCommandInk.tertiary)
                            .frame(minWidth: UIDevice.current.userInterfaceIdiom == .pad ? 44 : nil,
                                   minHeight: UIDevice.current.userInterfaceIdiom == .pad ? 44 : nil)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Language.get("Dismiss", alter: "إغلاق"))
                }

                ForEach(scanAmbiguousMatches, id: \.accessoryID) { candidate in
                    Button {
                        scanAmbiguousMatches = []
                        commitScannedSelection(candidate)
                    } label: {
                        HStack(spacing: AdminSpacing.sm) {
                            if let colour = candidate.variantColorDictionary
                                .flatMap({ PPAccessoryVariantColor(dictionary: $0) }) {
                                Circle()
                                    .fill(Color(uiColor: colour.uiColor))
                                    .frame(width: 14, height: 14)
                                    .overlay(
                                        Circle().strokeBorder(
                                            colour.requiresContrastBorder
                                                ? AdminSurface.primaryText.opacity(0.3)
                                                : Color.clear,
                                            lineWidth: 1
                                        )
                                    )
                                // Swatch plus text, never swatch alone.
                                Text(colour.localizedName)
                                    .font(AdminType.caption2Bold)
                                    .foregroundColor(AdminSurface.primaryText)
                            }
                            Text(candidate.name)
                                .font(AdminType.caption)
                                .foregroundColor(AdminSurface.primaryText)
                                .lineLimit(1)
                            Spacer()
                            Text(verbatim: candidate.sku ?? candidate.accessoryID)
                                .font(AdminType.caption2.monospaced())
                                .foregroundColor(AdminCommandInk.tertiary)
                                .environment(\.layoutDirection, .leftToRight)
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, AdminSpacing.sm)
            .padding(.vertical, AdminSpacing.xs)
            .background(AdminSurface.amber.opacity(0.10))
        } else if viewModel.isCatalogLoading && viewModel.allAccessories.isEmpty {
            HStack(spacing: AdminSpacing.sm) {
                ProgressView()
                    .scaleEffect(0.8)
                    .tint(AdminSurface.primary)
                Text(Language.get("POS_Catalog_Loading", alter: "جارٍ مزامنة الكتالوج…"))
                    .font(AdminType.caption)
                    .foregroundColor(AdminSurface.secondaryText)
                Spacer()
            }
            .padding(.horizontal, AdminSpacing.sm)
            .frame(minHeight: 28)
            .accessibilityElement(children: .combine)
        } else if viewModel.catalogErrorMessage != nil && viewModel.allAccessories.isEmpty {
            HStack(spacing: AdminSpacing.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(Color(uiColor: .ppError))
                Text(Language.get("POS_Catalog_LoadFailed", alter: "تعذر تأكيد الكتالوج المباشر"))
                    .font(AdminType.caption)
                    .foregroundColor(AdminSurface.primaryText)
                    .lineLimit(2)
                Spacer(minLength: AdminSpacing.xs)
                Button {
                    viewModel.retryCatalog()
                } label: {
                    Text(Language.get("POS_Retry", alter: "إعادة المحاولة"))
                        .font(AdminType.captionBold)
                        .foregroundColor(AdminSurface.primary)
                        .frame(minHeight: AdminTouchTarget.minimum)
                        .padding(.horizontal, AdminSpacing.sm)
                }
            }
            .padding(.leading, AdminSpacing.sm)
            .background(Color(uiColor: .ppError).opacity(0.08), in: RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous))
            .accessibilityElement(children: .contain)
        } else if let code = lastScannedCode,
                  viewModel.catalogSearchText == code,
                  viewModel.catalogResults.isEmpty {
            HStack(spacing: AdminSpacing.sm) {
                Image(systemName: "barcode.viewfinder")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Color(uiColor: .ppWarning))

                VStack(alignment: .leading, spacing: 0) {
                    Text(Language.get("POS_Scan_NoMatch_Title", alter: "لم يُعثر على منتج بهذا الرمز"))
                        .font(AdminType.captionBold)
                        .foregroundColor(AdminSurface.primaryText)
                    Text(
                        String(
                            format: Language.get(
                                "POS_Scan_NoMatch_Subtitle_Format",
                                alter: "الرمز %@ لا يطابق اسماً أو معرّفاً في الكتالوج الحالي."
                            ),
                            code
                        )
                    )
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText)
                    .lineLimit(2)
                    .environment(\.layoutDirection, .leftToRight)
                }

                Spacer(minLength: AdminSpacing.xs)

                Button {
                    isShowingScanner = true
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(AdminSurface.primary)
                        .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                }
                .accessibilityLabel(Language.get("POS_Scanner_Retry", alter: "إعادة فحص الكاميرا"))
            }
            .padding(.leading, AdminSpacing.sm)
            .background(Color(uiColor: .ppWarning).opacity(0.09), in: RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous))
        } else if !viewModel.catalogSearchText.isEmpty || viewModel.catalogFilter != .all {
            let isScannedResult = lastScannedCode == viewModel.catalogSearchText
            if isScannedResult || !isProgressiveSearchEngaged {
                HStack(spacing: AdminSpacing.xs) {
                    Image(systemName: isScannedResult ? "checkmark.circle.fill" : viewModel.catalogFilter.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isScannedResult ? Color(uiColor: .ppSuccess) : viewModel.catalogFilter.accentColor)
                    Text(
                        String(
                            format: Language.get("POS_Catalog_ResultCount_Format", alter: "%ld نتيجة"),
                            viewModel.catalogResults.count
                        )
                    )
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.secondaryText)
                    .monospacedDigit()
                    Spacer()
                }
                .padding(.horizontal, AdminSpacing.sm)
                .frame(minHeight: 28)
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder
    private func catalogGrid(width: CGFloat, padCounter: Bool) -> some View {
        let items = viewModel.catalogDisplayItems
        if items.isEmpty && viewModel.allAccessories.isEmpty &&
            (viewModel.isCatalogLoading || viewModel.catalogErrorMessage != nil) {
            // The status row owns loading and retry. No empty results until a snapshot arrives.
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(true)
        } else if items.isEmpty {
            let trimmed = trimmedCatalogQuery
            let counts = !trimmed.isEmpty ? viewModel.progressiveDisplayCounts(for: trimmed) : [:]
            let allCount = counts[.all, default: 0]
            VStack(spacing: AdminSpacing.sm) {
                Image(systemName: trimmed.isEmpty ? "tray" : "magnifyingglass")
                    .font(.system(size: 26, weight: .light))
                    .foregroundColor(AdminSurface.secondaryText.opacity(0.55))
                Text(Language.get("POS_CatalogEmpty", alter: "لا توجد عناصر مطابقة"))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.secondaryText)
                if !trimmed.isEmpty || viewModel.catalogFilter != .all {
                    Text(Language.get("POS_CatalogEmptyHint", alter: "غيّر عبارة البحث أو حاول لاحقاً"))
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText.opacity(0.85))
                        .multilineTextAlignment(.center)
                }
                HStack(spacing: AdminSpacing.sm) {
                    if viewModel.catalogFilter != .all && allCount > 0 {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            viewModel.catalogFilter = .all
                        } label: {
                            Text(
                                String(
                                    format: Language.get("POS_Search_SearchAllScopeFormat", alter: "ابحث في كل المنتجات (%ld)"),
                                    allCount
                                )
                            )
                            .font(AdminType.captionBold)
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: AdminTouchTarget.minimum)
                            .background(AdminSurface.primary, in: Capsule())
                        }
                        .buttonStyle(POSVariantPressStyle())
                    }
                    if !trimmed.isEmpty {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            viewModel.catalogSearchText = ""
                            lastScannedCode = nil
                        } label: {
                            Text(Language.get("POS_Search_Clear", alter: "مسح البحث"))
                                .font(AdminType.captionBold)
                                .foregroundColor(AdminSurface.primary)
                                .padding(.horizontal, 14)
                                .frame(minHeight: AdminTouchTarget.minimum)
                                .background(AdminSurface.primarySoft, in: Capsule())
                        }
                        .buttonStyle(POSVariantPressStyle())
                    }
                }
            }
            .padding(.horizontal, AdminSpacing.lg)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                dismissKeyboard()
            }
            .onAppear {
                if isTransactionContextCollapsed {
                    withAnimation(AdminAnimation.motion(.spring(response: 0.35, dampingFraction: 0.82), reduceMotion: reduceMotion)) {
                        isTransactionContextCollapsed = false
                    }
                }
            }
        } else {
            ScrollView {
                LazyVGrid(
                    columns: catalogGridColumns(width: width, padCounter: padCounter),
                    spacing: padCounter ? 12 : 8
                ) {
                    ForEach(items) { item in
                        POSCatalogTile(
                            item: item,
                            quantities: viewModel.catalogQuantities(for: item),
                            salesChannel: viewModel.salesChannel,
                            currency: { formatCurrency($0) },
                            onTap: { rect in handleCatalogItemTap(item, from: rect) }
                        )
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 12)
                .background {
                    POSCatalogPanObserver { state, translation in
                        switch state {
                        case .began:
                            lastCatalogDragY = 0
                            catalogDirectionalTravel = 0
                            dismissKeyboard()
                        case .changed:
                            guard abs(translation.y) > abs(translation.x) else { return }
                            if !padCounter { handleCatalogDrag(translation.y) }
                        case .ended, .cancelled, .failed:
                            lastCatalogDragY = 0
                            catalogDirectionalTravel = 0
                        default:
                            break
                        }
                    }
                }
            }
            .posScrollDismissesKeyboardCompat()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func catalogGridColumns(width: CGFloat, padCounter: Bool) -> [GridItem] {
        if padCounter {
            let minimum: CGFloat = dynamicTypeSize >= .xLarge ? 214 : 190
            let columns = min(5, max(2, Int((width - 12) / (minimum + 12))))
            return Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12), count: columns)
        }
        let count = dynamicTypeSize.isAccessibilitySize ? 1 :
            (width < 360 || dynamicTypeSize >= .xxLarge ? 2 : 3)
        return Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: 8),
            count: count
        )
    }

    // MARK: - Scroll Header Pinning & Apex Choreography

    private func handleCatalogDrag(_ translationY: CGFloat) {
        let delta = translationY - lastCatalogDragY
        lastCatalogDragY = translationY
        guard delta != 0 else { return }

        // Accumulate slow movement too; reverse immediately when the finger
        // changes direction. Global gesture coordinates ignore header resizing.
        if (delta > 0 && catalogDirectionalTravel < 0)
            || (delta < 0 && catalogDirectionalTravel > 0) {
            catalogDirectionalTravel = delta
        } else {
            catalogDirectionalTravel += delta
        }
        guard abs(catalogDirectionalTravel) >= 18 else { return }
        let shouldCollapse = catalogDirectionalTravel < 0
        guard shouldCollapse != isTransactionContextCollapsed else { return }
        // Animate only the header and separator, never the live product grid.
        isTransactionContextCollapsed = shouldCollapse
    }

    // MARK: - Interaction

    private func handleSearchSubmit() {
        dismissKeyboard()
        let query = viewModel.catalogSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        viewModel.recordSearchHistory(query)

        switch viewModel.resolveScannedCode(query) {
        case .resolved(let product, let matchedGroup):
            if viewModel.hasVariantOptions(for: product) {
                commitScannedSelection(product, matchedGroup: matchedGroup)
            }
        case .ambiguous(let matches):
            scanAmbiguousMatches = matches
        case .notFound:
            break
        }
    }

    private func handleCatalogItemTap(_ item: POSCatalogDisplayItem, from rect: CGRect) {
        dismissKeyboard()
        guard !viewModel.isCheckoutBusy else { return }

        switch item {
        case .single(let accessory):
            handleCatalogTap(accessory, from: rect)
        case .family(let familyId, let members, let primary):
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            variantPicker.open(familyId: familyId, members: members, primary: primary, focusedAccessoryID: primary.accessoryID)
        }
    }

    private func handleCatalogTap(_ accessory: PetAccessory, from rect: CGRect) {
        dismissKeyboard()
        guard !viewModel.isCheckoutBusy else { return }

        // Console parity: an individually tracked live pet must go through the
        // exact-animal picker; it is never incremented by quantity.
        if accessory.pos_isIndividuallyTrackedLivePet {
            openUnitPicker(for: accessory)
            return
        }

        // Multi-unit sell check: If the item has more than 1 sell unit for the current channel,
        // present the unit selection sheet so the operator chooses which unit to sell.
        if accessory.pos_hasMultipleSellUnits(for: viewModel.salesChannel) {
            openSellUnitPicker(for: accessory)
            return
        }

        let added = viewModel.addToCart(accessory)
        guard added else {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        runFlyToCart(accessory: accessory, from: rect)
    }

    /// Commits a scanned resolution to the cart.
    ///
    /// A scan must obey the same rule as a catalog tap: an individually tracked
    /// live pet is never added by quantity, it has to resolve to an exact animal.
    /// Both scan outcomes route through here so the guard cannot be bypassed by
    /// the scanner the way it was when each path called `addToCart` directly.
    private func commitScannedSelection(_ accessory: PetAccessory, matchedGroup: POSQuantityGroupInfo? = nil) {
        if accessory.pos_isIndividuallyTrackedLivePet {
            openUnitPicker(for: accessory)
            return
        }
        // If the scanned item has variant options (multiple members in the family),
        // show options and focus the target scanned item!
        if viewModel.hasVariantOptions(for: accessory) {
            let members = viewModel.variantMembers(for: accessory)
            let familyId = (accessory.productFamilyId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            variantPicker.open(familyId: familyId, members: members, primary: accessory,
                               focusedAccessoryID: accessory.accessoryID, isScannedMatch: true,
                               scannedQuantityGroupID: matchedGroup?.id)
            return
        }
        if let g = matchedGroup {
            let added = viewModel.addToCart(accessory, group: g, quantity: 1)
            if added { pulseCart() }
            return
        }
        if accessory.pos_hasMultipleSellUnits(for: viewModel.salesChannel) {
            openSellUnitPicker(for: accessory)
            return
        }
        let added = viewModel.addToCart(accessory)
        if added { pulseCart() }
    }

    private func openUnitPicker(for accessory: PetAccessory) {
        let preselected = viewModel.cartIndex(for: accessory.accessoryID)
            .map { viewModel.cartItems[$0].unitIDs } ?? []
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        unitPicker.open(product: accessory, preselected: preselected)
    }

    private func openSellUnitPicker(for accessory: PetAccessory, cartItem: POSCartItem? = nil, selectedGroupID: String? = nil) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        sellUnitPicker.open(
            product: accessory,
            selectedGroupID: selectedGroupID,
            cartItem: cartItem,
            channel: viewModel.salesChannel
        )
    }

    private func confirmUnitSelection() {
        guard let product = unitPicker.product else { return }
        let selected = unitPicker.selectedUnitIDs
        guard !selected.isEmpty else {
            unitPicker.errorMessage = Language.get("POS_ExactAnimalRequired", alter: "اختر حيواناً متاحاً واحداً على الأقل قبل إضافة هذا النوع إلى السلة.")
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        let byID = unitPicker.units.reduce(into: [String: POSAnimalUnit]()) { $0[$1.unitID] = $1 }
        let units = selected.compactMap { byID[$0] }.filter { $0.isSelectable }
        guard !units.isEmpty else {
            unitPicker.errorMessage = Language.get("POS_ExactAnimalChanged", alter: "تغيرت سجلات الحيوانات المتاحة. راجع الاختيار المحدد قبل الدفع.")
            return
        }
        viewModel.applyUnitSelection(product: product, units: units)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        unitPicker.close()
        pulseCart()
    }

    // MARK: - Quantity Editing

    private func handleQuantityTap(for item: POSCartItem) {
        if item.isIndividuallyTracked {
            openUnitPicker(for: item.accessory)
        } else if item.accessory.pos_hasMultipleSellUnits(for: viewModel.salesChannel) {
            openSellUnitPicker(for: item.accessory, cartItem: item)
        } else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            quantityEditingItem = item
        }
    }

    /// Preset chips for the cart-quantity number pad.
    ///
    /// Built outside the sheet's `@ViewBuilder` closure: a `ViewBuilder` only
    /// accepts declarations and view-producing statements, so conditional
    /// array construction has to live in a plain function.
    ///
    /// The "full stock" chip is omitted when the branch has nothing available,
    /// because a `.set(0)` shortcut labelled "كامل المخزون (0)" would read as a
    /// stock action while actually clearing the line.
    private func quantityPadChips(maxGroups: Int) -> [PPTactilePresetChip] {
        var chips: [PPTactilePresetChip] = [
            PPTactilePresetChip(title: "+1".normalizedEnglishDigits, action: .delta(1)),
            PPTactilePresetChip(title: "+5".normalizedEnglishDigits, action: .delta(5)),
            PPTactilePresetChip(title: "+10".normalizedEnglishDigits, action: .delta(10))
        ]

        if maxGroups > 0 {
            chips.append(
                PPTactilePresetChip(
                    title: String(format: Language.get("Max_Stock_Format", alter: "كامل المخزون (%d)"), maxGroups).normalizedEnglishDigits,
                    icon: "shippingbox.fill",
                    action: .set(Double(maxGroups)),
                    tint: AdminSurface.primary
                )
            )
        }

        chips.append(
            PPTactilePresetChip(
                title: Language.get("Remove_From_Cart", alter: "حذف من السلة"),
                icon: "trash.fill",
                action: .set(0),
                tint: AdminSurface.crimson
            )
        )

        return chips
    }

    // MARK: - Motion

    private func runFlyToCart(accessory: PetAccessory, from rect: CGRect) {
        guard !reduceMotion, cartAnchor != .zero, rect != .zero else {
            pulseCart()
            return
        }

        flyProgress = 0
        let flight = POSFlyPayload(accessory: accessory, start: rect, end: cartAnchor)
        flyPayload = flight

        withAnimation(.timingCurve(0.22, 0.61, 0.36, 1, duration: 0.58)) {
            flyProgress = 1
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.58) {
            guard flyPayload?.id == flight.id else { return }
            flyPayload = nil
            flyProgress = 0
            pulseCart()
        }
    }

    private func pulseCart() {
        guard !reduceMotion else { return }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.5)) {
            cartPulse = 1.08
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                cartPulse = 1
            }
        }
    }

    private func flyingGhost(_ payload: POSFlyPayload) -> some View {
        POSCatalogThumbnail(accessory: payload.accessory)
            .frame(width: max(payload.start.width * 0.52, 44), height: max(payload.start.width * 0.52, 44))
            .clipShape(RoundedRectangle(cornerRadius: AdminRadius.medium))
            .overlay(
                RoundedRectangle(cornerRadius: AdminRadius.medium)
                    .stroke(AdminSurface.primary.opacity(0.35), lineWidth: 1)
            )
            .modifier(
                POSFlyArc(
                    progress: flyProgress,
                    start: CGPoint(x: payload.start.midX, y: payload.start.midY),
                    end: CGPoint(x: payload.end.midX, y: payload.end.midY),
                    control: CGPoint(
                        x: (payload.start.midX + payload.end.midX) / 2,
                        y: min(payload.start.midY, payload.end.midY) - 110
                    )
                )
            )
    }

// MARK: - POS Checkout Tray

private struct POSCheckoutContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct POSCheckoutFooterHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 78
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct POSApexFlightDeck: View {
    @ObservedObject var viewModel: POSFastSellViewModel
    let currency: (Double) -> String
    let cartPulse: CGFloat
    let availableHeight: CGFloat
    var bottomSafeAreaInset: CGFloat = 0
    var isSidePanel: Bool = false
    var isPadCounter: Bool = false
    let isSearching: Bool
    let endSearch: () -> Void
    let onOpenUnitPicker: (PetAccessory) -> Void
    let onOpenDiscount: () -> Void
    let onOpenDeliveryFee: () -> Void
    let onClearCart: () -> Void
    var onTapQuantity: ((POSCartItem) -> Void)? = nil
    var onOpenSellUnitPicker: ((POSCartItem) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var tenderedAmount: Double?
    @State private var isCustomTender = false
    @State private var showsCustomCashSheet = false
    @State private var isShowingScanner = false
    @State private var isCartExpanded = false
    @State private var isTrayExpanded = false
    @State private var contentHeight: CGFloat = 112
    @State private var footerHeight: CGFloat = 66
    @State private var padPaymentHeight: CGFloat = 396

    private var accentInk: Color {
        colorScheme == .dark ? Color(uiColor: .ppAccentText) : AdminSurface.primaryPressed
    }
    private var hasItems: Bool { !viewModel.cartItems.isEmpty }
    private var scrollsCompletion: Bool { dynamicTypeSize.isAccessibilitySize || availableHeight < 420 }
    private var maximumDetailsHeight: CGFloat {
        max(72, availableHeight * (isSidePanel ? 0.88 : (scrollsCompletion ? 0.60 : (isTrayExpanded ? 0.55 : 0.40))) - (hasItems && !scrollsCompletion ? footerHeight : 0) - (isSidePanel ? 0 : bottomSafeAreaInset))
    }
    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.9) }
    private var isCash: Bool { viewModel.selectedPaymentMethod == "cash" }
    private var received: Double { tenderedAmount ?? viewModel.cartTotal }
    private var balance: Double { POSMoney.round(received - viewModel.cartTotal) }
    private var hasShortfall: Bool { isCash && balance < 0 }
    private var selectedMethod: (key: String, title: String, icon: String) {
        viewModel.paymentMethods.first { $0.key == viewModel.selectedPaymentMethod }
            ?? viewModel.paymentMethods.first
            ?? (key: "cash", title: Language.get("POS_Cash", alter: "نقدي"), icon: "banknote.fill")
    }
    private var primaryPaymentMethods: [(key: String, title: String, icon: String)] {
        viewModel.paymentMethods.filter { ["cash", "card", "credit"].contains($0.key) }
    }
    private var otherPaymentMethods: [(key: String, title: String, icon: String)] {
        viewModel.paymentMethods.filter { !["cash", "card", "credit"].contains($0.key) }
    }
    private var usesOtherMethod: Bool { otherPaymentMethods.contains { $0.key == viewModel.selectedPaymentMethod } }
    private var tenderSuggestions: [Double] {
        Array([50.0, 100, 200, 500, 1000].filter { $0 > viewModel.cartTotal }.prefix(2))
    }
    private var cartCountText: String {
        String(format: Language.get("POS_Checkout_ItemCount", alter: "%ld items"), viewModel.cartItemCount)
    }

    var body: some View {
        Group {
            if !isSidePanel && !hasItems {
                EmptyView()
            } else {
                Group {
                    if isPadCounter {
                        padCheckout
                    } else {
                        compactCheckout
                    }
                }
                .disabled(viewModel.isCheckoutBusy)
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: POSCartAnchorKey.self, value: geometry.frame(in: .named(POSFastSellSpace.root)))
                    }
                }
                .sheet(isPresented: $showsCustomCashSheet) { customCashSheet }
                .fullScreenCover(isPresented: $isShowingScanner) {
                    PPScannerView(
                        cartTotal: viewModel.cartTotal,
                        onAttach: { cheque in
                            viewModel.attachedCheque = cheque
                            isShowingScanner = false
                        },
                        onDismiss: { isShowingScanner = false }
                    )
                    .environment(\.layoutDirection, layoutDirection)
                }
            }
        }
        .onAppear { if isSidePanel { isTrayExpanded = true } }
        .onChange(of: isSidePanel) { wide in
            if wide { isTrayExpanded = true }
        }
        .onChange(of: hasItems) { populated in
            if !populated {
                tenderedAmount = nil
                isCustomTender = false
                isCartExpanded = false
                isTrayExpanded = isSidePanel
            } else if isSidePanel {
                isTrayExpanded = true
            }
        }
        .onChange(of: viewModel.cartItems.count) { newCount in
            if newCount > 1 {
                isCartExpanded = true
            }
        }
        .onChange(of: isTrayExpanded) { expanded in
            if expanded && viewModel.cartItems.count > 1 {
                isCartExpanded = true
            }
        }
        // An explicit tender is money the cashier entered. Keep it when the
        // total changes; a shortage must never silently become exact payment.
    }

    private var compactCheckout: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: isTrayExpanded ? 12 : 8) {
                    if isSearching && hasItems {
                        searchBasket
                    } else if hasItems {
                        if isTrayExpanded {
                            checkoutHeading
                            cartPeekDrawer
                            Rectangle().fill(AdminSurface.hairline).frame(height: 0.5).accessibilityHidden(true)
                            paymentMethodSelector
                            paymentDetail
                        } else if isCash && tenderedAmount == nil && viewModel.deliveryFee == 0 &&
                                    viewModel.appliedDiscount == nil && !dynamicTypeSize.isAccessibilitySize {
                            quickCashSummary
                        } else {
                            checkoutHeading
                            compactPaymentRow
                        }
                        if let message = viewModel.creditAccessMessage {
                            paymentNote(icon: "lock.fill", text: message)
                                .accessibilityIdentifier("pos.checkout.creditAccess")
                        }
                        if scrollsCompletion { completionControl }
                    } else {
                        emptyCheckout
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, isTrayExpanded ? 14 : 12)
                .padding(.bottom, isTrayExpanded ? 14 : 12)
                .background {
                    GeometryReader { geometry in
                        Color.clear.preference(key: POSCheckoutContentHeightKey.self, value: geometry.size.height)
                    }
                }
            }
            // Ordinary checkout keeps the action pinned. Accessibility text
            // and short windows scroll the complete surface without clipping.
            .frame(height: !hasItems && !isSidePanel ? 0 : min(contentHeight, maximumDetailsHeight))
            .clipped()
            .accessibilityHidden(!hasItems && !isSidePanel)
            .onPreferenceChange(POSCheckoutContentHeightKey.self) { height in
                if height > 0, abs(contentHeight - height) > 0.5 {
                    DispatchQueue.main.async {
                        contentHeight = height
                    }
                }
            }
            if hasItems && !scrollsCompletion && !isSearching {
                completionControl
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, bottomSafeAreaInset > 0 ? 6 : 12)
                    .background {
                        GeometryReader { geometry in
                            Color.clear.preference(key: POSCheckoutFooterHeightKey.self, value: geometry.size.height)
                        }
                    }
                    .onPreferenceChange(POSCheckoutFooterHeightKey.self) { height in
                        if height > 0, abs(footerHeight - height) > 0.5 {
                            DispatchQueue.main.async {
                                footerHeight = height
                            }
                        }
                    }
            }
            if !isSidePanel && hasItems && bottomSafeAreaInset > 0 {
                Color.clear
                    .frame(height: bottomSafeAreaInset)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: isSidePanel ? 680 : .infinity)
        .background {
            if isSidePanel {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AdminSurface.surface)
            } else {
                ZStack {
                    AdminSurface.surface
                    LinearGradient(
                        colors: [AdminSurface.primary.opacity(colorScheme == .dark ? 0.075 : 0.035), .clear],
                        startPoint: .top, endPoint: .bottom
                    )
                }
                .ignoresSafeArea(.container, edges: .bottom)
            }
        }
        .overlay(alignment: .top) {
            if isSidePanel {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1)
                    .allowsHitTesting(false)
            } else if hasItems {
                Rectangle().fill(AdminSurface.secondaryText.opacity(colorScheme == .dark ? 0.42 : 0.24))
                    .frame(height: 1 / UIScreen.main.scale)
                    .overlay(alignment: .top) {
                        LinearGradient(
                            colors: [.clear, Color.black.opacity(colorScheme == .dark ? 0.28 : 0.09)],
                            startPoint: .top, endPoint: .bottom
                        )
                        .frame(height: 14)
                        .offset(y: -14)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, isSidePanel ? 10 : 0)
        .padding(.bottom, isSidePanel ? 8 : 0)
    }

    private var basketRows: some View {
        POSStackedCartDeck(
            items: viewModel.cartItems,
            currency: currency,
            isExpanded: $isCartExpanded,
            isPadCounter: isPadCounter,
            onIncrease: { item in
                if item.isIndividuallyTracked { onOpenUnitPicker(item.accessory) }
                else { viewModel.increaseQuantity(item) }
            },
            onDecrease: { viewModel.decreaseQuantity($0) },
            onRemove: { viewModel.removeFromCart($0) },
            onOpenUnitPicker: onOpenUnitPicker,
            onBringToFront: { viewModel.bringItemToFront($0) },
            onTapQuantity: onTapQuantity,
            onOpenSellUnitPicker: onOpenSellUnitPicker
        )
    }

    // The basket scrolls independently when the actual translated total and
    // payment controls fit. A short window gets one continuous reading order.
    private var padCheckout: some View {
        GeometryReader { bounds in
            let pinAction = bounds.size.height >= 400
            let pinPayment = bounds.size.height >= padPaymentHeight + 250
            VStack(spacing: 0) {
                if hasItems {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 0) {
                            padCartHeading
                            basketRows
                            if !pinPayment { padPayment }
                            if !pinAction { completionControl.padding(.vertical, 10) }
                        }
                    }
                    .posScrollDismissesKeyboardCompat()
                    if pinPayment { padPayment }
                    if pinAction { completionControl.padding(.vertical, 10) }
                } else {
                    emptyCheckout
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
            }
            .padding(.horizontal, 16)
            .frame(width: bounds.size.width, height: bounds.size.height)
            .background(AdminSurface.surface)
            .overlay(alignment: .leading) {
                Rectangle().fill(AdminSurface.hairline).frame(width: AdminStroke.thin)
                    .accessibilityHidden(true)
            }
            .onPreferenceChange(POSCheckoutContentHeightKey.self) { height in
                if height > 0, abs(height - padPaymentHeight) > 1 {
                    padPaymentHeight = height
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("admin.pos.ipad.checkout")
    }

    private var padCartHeading: some View {
        HStack(spacing: 8) {
            Text(Language.get("POS_Cart", alter: nil))
                .font(AdminType.headlineBold)
                .accessibilityAddTraits(.isHeader)
            Text(cartCountText)
                .font(AdminType.subheadlineBold)
                .monospacedDigit()
                .foregroundStyle(AdminSurface.secondaryText)
            Spacer(minLength: 0)
            if viewModel.cartItems.count > 1 {
                Button {
                    withAnimation(motion) { isCartExpanded.toggle() }
                } label: {
                    Image(systemName: isCartExpanded ? "rectangle.compress.vertical" : "list.bullet")
                        .frame(width: 44, height: 44)
                        .foregroundStyle(accentInk)
                }
                .accessibilityLabel(Language.get(isCartExpanded ? "POS_Checkout_HideCart" : "POS_Checkout_ReviewCart", alter: nil))
                .accessibilityValue(Language.get(isCartExpanded ? "POS_Checkout_Expanded" : "POS_Checkout_Collapsed", alter: nil))
            }
            Button(action: onClearCart) {
                Image(systemName: "trash")
                    .foregroundStyle(AdminSurface.secondaryText)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(Language.get("POS_ClearCart", alter: nil))
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }

    private var padPayment: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().accessibilityHidden(true)
            VStack(spacing: 0) {
                padMoneyLine("POS_Subtotal", amount: viewModel.cartSubtotal)
                    .padding(.bottom, 4)
                padAdjustment(isDiscount: true)
                padAdjustment(isDiscount: false)
                padMoneyLine("POS_Checkout_AmountDue", amount: viewModel.cartTotal, total: true)
                    .padding(.top, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            paymentMethodSelector
            paymentDetail
            if let message = viewModel.creditAccessMessage {
                paymentNote(icon: "lock.fill", text: message)
                    .accessibilityIdentifier("pos.checkout.creditAccess")
            }
        }
        .padding(.top, 6)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: POSCheckoutContentHeightKey.self, value: geometry.size.height)
            }
        }
    }

    private func padMoneyLine(_ key: String, amount: Double, total: Bool = false) -> some View {
        let label = Text(Language.get(key, alter: nil))
            .font(total ? AdminType.calloutBold : AdminType.subheadline)
        let value = Text(currency(amount))
            .font(total ? PPBrandFont.bold(28, relativeTo: .title2) : AdminType.subheadlineBold)
            .monospacedDigit()
            .environment(\.layoutDirection, .leftToRight)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                label.fixedSize()
                Spacer(minLength: 0)
                value.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                label
                value.fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(AdminSurface.primaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func padAdjustment(isDiscount: Bool) -> some View {
        let amount = isDiscount ? viewModel.discountAmount : viewModel.deliveryFee
        let title = Language.get(isDiscount ? "POS_Discount" : "POS_DeliveryFee", alter: nil)
        return HStack(spacing: 0) {
            Button(action: isDiscount ? onOpenDiscount : onOpenDeliveryFee) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(accentInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentInk)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityValue(amount > 0 ? (isDiscount ? "−" : "") + currency(amount) : "")
            if amount > 0 {
                Button {
                    if isDiscount { viewModel.clearDiscount() } else { viewModel.clearDeliveryFee() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AdminSurface.secondaryText)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(Language.get(isDiscount ? "POS_RemoveDiscount" : "POS_RemoveDeliveryFee", alter: nil))
            }
            Spacer(minLength: 8)
            if amount > 0 {
                Text(verbatim: (isDiscount ? "−" : "") + currency(amount))
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(AdminSurface.primaryText)
                    .monospacedDigit()
                    .environment(\.layoutDirection, .leftToRight)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
    }

    // Keep the tender and expanded state in the parent while the keyboard is up.
    private var searchBasket: some View {
        Button(action: endSearch) {
            HStack(spacing: 8) {
                Label(cartCountText, systemImage: "basket")
                    .font(AdminType.subheadlineBold)
                Spacer(minLength: 4)
                Text(currency(viewModel.cartTotal))
                    .font(AdminType.headlineBold)
                    .monospacedDigit()
                    .environment(\.layoutDirection, .leftToRight)
                Image(systemName: "keyboard.chevron.compact.down")
                    .foregroundStyle(accentInk)
            }
            .foregroundStyle(AdminSurface.primaryText)
            .frame(minHeight: AdminTouchTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Language.get("Dismiss_Keyboard", alter: nil))
        .accessibilityIdentifier("pos.checkout.searchBasket")
    }

    // Standard exact-cash sales fit on one row. Reflow for long currency
    // strings and translated labels instead of truncating an amount.
    private var quickCashSummary: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                Button { showsCustomCashSheet = true } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(Language.get("POS_ExactCash", alter: nil))
                            Image(systemName: "square.and.pencil")
                        }
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.secondaryText)
                        Text(currency(viewModel.cartTotal))
                            .font(PPBrandFont.bold(24, relativeTo: .title3))
                            .monospacedDigit()
                            .foregroundStyle(AdminSurface.primaryText)
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    .fixedSize(horizontal: true, vertical: true)
                    .frame(minHeight: AdminTouchTarget.minimum)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Language.get("POS_Checkout_AmountDue", alter: nil))
                .accessibilityValue(currency(viewModel.cartTotal))
                .accessibilityHint(Language.get("POS_Checkout_EditCashHint", alter: nil))
                .accessibilityIdentifier("pos.checkout.exactCash")
                Spacer(minLength: 4)
                compactMethodMenu.fixedSize()
                trayDisclosureButton.fixedSize()
            }
            VStack(spacing: 8) {
                checkoutHeading
                compactPaymentRow
            }
        }
    }

    private var checkoutHeading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                amountHeading
                Spacer(minLength: 10)
                trayDisclosureButton
            }
            VStack(alignment: .leading, spacing: 6) {
                amountHeading
                trayDisclosureButton
            }
        }
    }

    private var amountHeading: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(Language.get("POS_Checkout_AmountDue", alter: "Amount due"))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.secondaryText)
                if viewModel.deliveryFee > 0 {
                    Text(String(format: Language.get("POS_DeliveryFee_Pill", alter: "(شامل توصيل %@)"), "\u{2066}\(currency(viewModel.deliveryFee))\u{2069}"))
                        .font(AdminType.caption)
                        .foregroundColor(Color(red: 0.1, green: 0.55, blue: 0.95))
                }
            }
            Text(currency(viewModel.cartTotal))
                .font(PPBrandFont.bold(26, relativeTo: .title2))
                .monospacedDigit()
                .foregroundColor(AdminSurface.primaryText)
                .environment(\.layoutDirection, .leftToRight)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var trayDisclosureButton: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(motion) { isTrayExpanded.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "basket")
                    .scaleEffect(reduceMotion ? 1 : cartPulse)
                    .accessibilityHidden(true)
                    .foregroundColor(accentInk)
                VStack(alignment: .leading, spacing: 2) {
                    Text(cartCountText).font(AdminType.subheadlineBold)
                    Text(Language.get(isTrayExpanded ? "POS_Checkout_CollapseTray" : "POS_Checkout_ExpandTray", alter: "Payment details"))
                        .font(AdminType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                }
                Image(systemName: isTrayExpanded ? "chevron.down" : "chevron.up")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(AdminSurface.primaryText)
            .padding(.leading, 4)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityValue(Language.get(isTrayExpanded ? "POS_Checkout_TrayExpanded" : "POS_Checkout_TrayCollapsed", alter: "Collapsed"))
        .accessibilityIdentifier("pos.checkout.toggleTray")
    }

    private var compactPaymentRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                compactMethodMenu
                compactPaymentStatus.frame(maxWidth: .infinity, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 6) {
                compactMethodMenu
                compactPaymentStatus
            }
        }
    }

    private var compactMethodMenu: some View {
        Menu {
            ForEach(viewModel.paymentMethods, id: \.key) { method in
                Button { selectMethod(method.key) } label: {
                    Label(Language.get(method.title, alter: method.key), systemImage: viewModel.selectedPaymentMethod == method.key ? "checkmark" : method.icon)
                }
                .disabled(method.key == "credit" && !viewModel.canIssueCredit)
                .accessibilityHint(method.key == "credit" ? (viewModel.creditAccessMessage ?? "") : "")
                .accessibilityIdentifier("pos.checkout.compactMethod.\(method.key)")
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: selectedMethod.icon)
                Text(Language.get(selectedMethod.title, alter: selectedMethod.key))
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(AdminType.footnoteBold)
            .foregroundColor(accentInk)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(AdminSurface.primarySoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityLabel(Language.get("POS_PaymentMethod", alter: "Payment method"))
        .accessibilityValue(Language.get(selectedMethod.title, alter: selectedMethod.key))
        .accessibilityIdentifier("pos.checkout.compactMethod")
    }

    @ViewBuilder private var compactPaymentStatus: some View {
        if isCash {
            Button { showsCustomCashSheet = true } label: {
                VStack(alignment: .trailing, spacing: 0) {
                    if tenderedAmount != nil {
                        Text(String(format: Language.get("POS_Checkout_ReceivedCompact", alter: "Received %@"), "\u{2066}\(currency(received))\u{2069}"))
                            .foregroundColor(AdminSurface.secondaryText)
                        Text(String(format: Language.get(hasShortfall ? "POS_Checkout_ShortfallCompact" : "POS_Checkout_ChangeCompact", alter: "Change %@"), "\u{2066}\(currency(abs(balance)))\u{2069}"))
                            .foregroundColor(hasShortfall ? AdminSurface.danger : AdminSurface.primaryText)
                    } else {
                        Label(Language.get("POS_ExactCash", alter: "Exact amount"), systemImage: "square.and.pencil")
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }
                .font(AdminType.captionBold)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Language.get("POS_Checkout_EditCashHint", alter: "Edit the cash received"))
        } else if viewModel.selectedPaymentMethod == "cheque" {
            Button { isShowingScanner = true } label: {
                Label(Language.get(viewModel.attachedCheque == nil ? "PPScanner_ScanCheque" : "PPScanner_ReplaceCheque", alter: "Attach cheque"),
                      systemImage: viewModel.attachedCheque == nil ? "camera.viewfinder" : "doc.text.image")
                    .font(AdminType.captionBold)
                    .foregroundColor(accentInk)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        } else {
            Text(Language.get("POS_Checkout_ConfirmPaymentCompact", alter: "Confirm payment received"))
                .font(AdminType.caption)
                .foregroundColor(AdminSurface.secondaryText)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var cartPeekDrawer: some View {
        VStack(spacing: 10) {
            basketRows
            if viewModel.discountAmount > 0 || viewModel.deliveryFee > 0 {
                HStack(spacing: 8) {
                    if viewModel.discountAmount > 0 {
                        Text(currency(viewModel.cartSubtotal))
                            .font(AdminType.caption)
                            .strikethrough()
                            .foregroundColor(AdminSurface.secondaryText)
                            .environment(\.layoutDirection, .leftToRight)
                            .accessibilityLabel(Language.get("POS_Subtotal", alter: "Subtotal") + " " + currency(viewModel.cartSubtotal))
                    }
                    if viewModel.deliveryFee > 0 {
                        Text(String(format: Language.get("POS_Checkout_DeliveryFeeValue", alter: "توصيل · %@"), "\u{2066}\(currency(viewModel.deliveryFee))\u{2069}"))
                            .font(AdminType.captionBold)
                            .foregroundColor(Color(red: 0.1, green: 0.55, blue: 0.95))
                            .environment(\.layoutDirection, .leftToRight)
                    }
                    Spacer()
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                Button(action: onOpenDiscount) {
                    Label {
                        Text(viewModel.discountAmount > 0
                             ? String(format: Language.get("POS_Checkout_DiscountValue", alter: "Discount · %@"), "\u{2066}\(currency(viewModel.discountAmount))\u{2069}")
                             : Language.get("POS_AddDiscount", alter: "Add discount"))
                            .font(AdminType.footnoteBold)
                            .multilineTextAlignment(.leading)
                    } icon: { Image(systemName: "tag") }
                    .frame(minHeight: 44)
                    .foregroundColor(accentInk)
                }
                .buttonStyle(.plain)
                if viewModel.discountAmount > 0 {
                    Button { viewModel.clearDiscount() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(AdminSurface.secondaryText)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Language.get("POS_RemoveDiscount", alter: "Remove discount"))
                }

                Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                Button(action: onOpenDeliveryFee) {
                    Label {
                        Text(viewModel.deliveryFee > 0
                             ? String(format: Language.get("POS_Checkout_DeliveryFeeValue", alter: "Delivery · %@"), "\u{2066}\(currency(viewModel.deliveryFee))\u{2069}")
                             : Language.get("POS_AddDeliveryFee", alter: "Delivery fee"))
                            .font(AdminType.footnoteBold)
                            .multilineTextAlignment(.leading)
                    } icon: { Image(systemName: "box.truck") }
                    .frame(minHeight: 44)
                    .foregroundColor(viewModel.deliveryFee > 0 ? Color(red: 0.1, green: 0.55, blue: 0.95) : accentInk)
                }
                .buttonStyle(.plain)
                if viewModel.deliveryFee > 0 {
                    Button { viewModel.clearDeliveryFee() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(AdminSurface.secondaryText)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(Language.get("POS_RemoveDeliveryFee", alter: "Remove delivery fee"))
                }

                Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                Spacer(minLength: 0)
                if viewModel.cartItems.count > 1 {
                    Button {
                        withAnimation(motion) { isCartExpanded.toggle() }
                    } label: {
                        Image(systemName: isCartExpanded ? "rectangle.compress.vertical" : "list.bullet")
                            .foregroundColor(accentInk)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Language.get(isCartExpanded ? "POS_Checkout_HideCart" : "POS_Checkout_ReviewCart", alter: "Review cart"))
                    .accessibilityValue(Language.get(isCartExpanded ? "POS_Checkout_Expanded" : "POS_Checkout_Collapsed", alter: "Collapsed"))
                }
                Button(action: onClearCart) {
                    Image(systemName: "trash")
                        .foregroundColor(AdminSurface.secondaryText)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(Language.get("POS_ClearCart", alter: "Clear cart"))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var compactPadMethods: Bool {
        isPadCounter && dynamicTypeSize <= .large && !usesOtherMethod
    }

    private var paymentMethodSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Language.get("POS_PaymentMethod", alter: "Payment method"))
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)
            let count = dynamicTypeSize.isAccessibilitySize ? 1 : (compactPadMethods ? 4 : 2)
            let columns = Array(repeating: GridItem(.flexible(), spacing: compactPadMethods ? 4 : nil), count: count)
            LazyVGrid(columns: columns, spacing: compactPadMethods ? 4 : 10) {
                ForEach(primaryPaymentMethods, id: \.key) { method in
                    Button { selectMethod(method.key) } label: {
                        methodLabel(title: Language.get(method.title, alter: method.key), icon: method.icon,
                                    selected: viewModel.selectedPaymentMethod == method.key,
                                    enabled: method.key != "credit" || viewModel.canIssueCredit)
                    }
                    .buttonStyle(.plain)
                    .disabled(method.key == "credit" && !viewModel.canIssueCredit)
                    .accessibilityHint(method.key == "credit" ? (viewModel.creditAccessMessage ?? "") : "")
                    .accessibilityAddTraits(viewModel.selectedPaymentMethod == method.key ? .isSelected : [])
                    .accessibilityIdentifier("pos.checkout.method.\(method.key)")
                }
                Menu {
                    ForEach(otherPaymentMethods, id: \.key) { method in
                        Button { selectMethod(method.key) } label: {
                            Label(Language.get(method.title, alter: method.key), systemImage: viewModel.selectedPaymentMethod == method.key ? "checkmark" : method.icon)
                        }
                    }
                } label: {
                    methodLabel(
                        title: usesOtherMethod ? Language.get(selectedMethod.title, alter: selectedMethod.key) : Language.get("POS_Checkout_OtherMethods", alter: "Other"),
                        icon: usesOtherMethod ? selectedMethod.icon : "ellipsis",
                        selected: usesOtherMethod,
                        disclosure: true
                    )
                }
                .accessibilityLabel(Language.get("POS_Checkout_OtherMethodsLabel", alter: "Other payment methods"))
                .accessibilityValue(usesOtherMethod ? Language.get(selectedMethod.title, alter: selectedMethod.key) : "")
                .accessibilityAddTraits(usesOtherMethod ? .isSelected : [])
                .accessibilityIdentifier("pos.checkout.otherMethods")
            }
        }
    }

    private func methodLabel(title: String, icon: String, selected: Bool, disclosure: Bool = false, enabled: Bool = true) -> some View {
        HStack(spacing: 6) {
            if !compactPadMethods { Image(systemName: icon).font(.system(size: 15, weight: .semibold)) }
            Text(title).font(compactPadMethods ? AdminType.footnoteBold : AdminType.subheadlineBold)
                .fixedSize(horizontal: false, vertical: true)
            if disclosure && !compactPadMethods { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }
        }
        .multilineTextAlignment(.center)
        .foregroundColor(enabled ? (selected ? accentInk : AdminSurface.primaryText) : AdminSurface.secondaryText)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(selected ? AdminSurface.primarySoft : AdminSurface.control,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? AdminSurface.primary : .clear, lineWidth: 1.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func selectMethod(_ key: String) {
        guard !viewModel.isCheckoutBusy, key != viewModel.selectedPaymentMethod else { return }
        guard key != "credit" || viewModel.canIssueCredit else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(motion) { viewModel.selectPaymentMethod(key) }
        // Keep the cash entry when briefly consulting another payment method.
        // It is submitted only for cash, and is cleared with the completed cart.
    }

    @ViewBuilder private var paymentDetail: some View {
        if isCash { cashTenderAssistantStrip }
        else if viewModel.selectedPaymentMethod == "cheque" { chequeAttachmentStrip }
        else if viewModel.selectedPaymentMethod == "credit" {
            paymentNote(icon: selectedMethod.icon, text: Language.get("POS_Credit_CheckoutHint", alter: nil))
        }
        else {
            paymentNote(
                icon: selectedMethod.icon,
                text: Language.get(
                    viewModel.selectedPaymentMethod == "card" ? "POS_Checkout_CardHint"
                        : viewModel.selectedPaymentMethod == "fawry" ? "POS_FawryHint" : "POS_BankTransferHint",
                    alter: "Confirm payment was received before completing the sale."
                )
            )
        }
    }

    @ViewBuilder
    private var tenderChoices: some View {
        tenderButton(title: Language.get("POS_ExactCash", alter: "Exact amount"), selected: tenderedAmount == nil) {
            tenderedAmount = nil
            isCustomTender = false
        }
        ForEach(tenderSuggestions, id: \.self) { amount in
            tenderButton(title: currency(amount), selected: !isCustomTender && tenderedAmount == amount) {
                tenderedAmount = amount
                isCustomTender = false
            }
        }
        tenderButton(title: Language.get("POS_Custom", alter: "Custom"), selected: isCustomTender, icon: "square.and.pencil") {
            showsCustomCashSheet = true
        }
    }

    private var cashTenderAssistantStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if isPadCounter {
                    let count = dynamicTypeSize <= .large ? tenderSuggestions.count + 2 : 2
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: count), spacing: 6) {
                        tenderChoices
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) { tenderChoices }
                    }
                }
            }
            .accessibilityLabel(Language.get("POS_Checkout_CashReceived", alter: "Cash received"))
            if tenderedAmount != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        moneyReadout(label: Language.get("POS_Checkout_CashReceived", alter: "Received"), amount: received, emphasis: false)
                        Spacer(minLength: 4)
                        balanceReadout
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        moneyReadout(label: Language.get("POS_Checkout_CashReceived", alter: "Received"), amount: received, emphasis: false)
                        balanceReadout
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(hasShortfall ? AdminSurface.danger.opacity(0.08) : AdminSurface.control,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    private var balanceReadout: some View {
        moneyReadout(label: Language.get(hasShortfall ? "POS_Checkout_Shortfall" : "POS_Checkout_Change", alter: "Change"),
                     amount: abs(balance), emphasis: true)
            .foregroundColor(hasShortfall ? AdminSurface.danger : AdminSurface.primaryText)
    }

    private func moneyReadout(label: String, amount: Double, emphasis: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(AdminType.caption).foregroundColor(AdminSurface.secondaryText)
            Text(currency(amount))
                .font(isPadCounter && emphasis ? PPBrandFont.bold(22, relativeTo: .title3) : (emphasis ? AdminType.headlineBold : AdminType.subheadlineBold))
                .monospacedDigit()
                .environment(\.layoutDirection, .leftToRight)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func tenderButton(title: String, selected: Bool, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(motion, action)
        } label: {
            HStack(spacing: 5) {
                if let icon, !isPadCounter { Image(systemName: icon) }
                Text(title).fixedSize(horizontal: !isPadCounter, vertical: isPadCounter)
            }
            .font(AdminType.footnoteBold)
            .foregroundColor(selected ? accentInk : AdminSurface.primaryText)
            .padding(.horizontal, isPadCounter ? 4 : 12)
            .frame(maxWidth: isPadCounter ? .infinity : nil, minHeight: 44)
            .background(selected ? AdminSurface.primarySoft : AdminSurface.control, in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? AdminSurface.primary.opacity(0.6) : .clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var chequeAttachmentStrip: some View {
        Button { isShowingScanner = true } label: {
            HStack(alignment: .center, spacing: 10) {
                if let cheque = viewModel.attachedCheque {
                    Image(uiImage: cheque.image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundColor(accentInk)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    if let cheque = viewModel.attachedCheque {
                        Text(cheque.bankName.isEmpty ? Language.get("PPScanner_ChequeAttached", alter: "Cheque attached") : cheque.bankName)
                            .font(AdminType.subheadlineBold)
                        Text(String(format: Language.get("PPScanner_AttachedChequeNumber", alter: "Cheque no. %@"), "\u{2066}\(cheque.chequeNumber)\u{2069}"))
                            .font(AdminType.caption)
                            .foregroundColor(AdminSurface.secondaryText)
                        if let amount = cheque.amount {
                            Text(currency(amount)).font(AdminType.footnoteBold).environment(\.layoutDirection, .leftToRight)
                        }
                        Text(Language.get("PPScanner_ReplaceCheque", alter: "Replace"))
                            .font(AdminType.footnoteBold).foregroundColor(accentInk)
                    } else {
                        Text(Language.get("PPScanner_ScanCheque", alter: "Scan and attach cheque")).font(AdminType.subheadlineBold)
                        Text(Language.get("PPScanner_ChequeRequired", alter: "Required to complete sale"))
                            .font(AdminType.caption).foregroundColor(AdminSurface.secondaryText)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: layoutDirection == .rightToLeft ? "chevron.left" : "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .foregroundColor(AdminSurface.primaryText)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func paymentNote(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(AdminType.footnote)
        .foregroundColor(AdminSurface.secondaryText)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    private var completionControl: some View {
        VStack(alignment: .leading, spacing: 8) {
            if viewModel.hasExpiredItems {
                paymentNote(icon: "exclamationmark.octagon.fill", text: Language.get("pos_checkout_blocked_expired", alter: "Remove expired items before completing the sale."))
            } else if hasShortfall {
                paymentNote(icon: "exclamationmark.circle", text: Language.get("POS_Checkout_ShortfallHint", alter: "Enter the remaining cash or choose another payment method."))
            }
            if viewModel.isCheckoutBusy {
                // The blocking overlay is the only owner of processing feedback.
                Color.clear.frame(height: 56).accessibilityHidden(true)
            } else if viewModel.selectedPaymentMethod == "credit" {
                let isApprovalRequired = viewModel.creditRecovery?.approvalRequestJSON != nil
                let titleKey: String = {
                    if viewModel.creditRecovery != nil || viewModel.creditRecoveryError != nil {
                        return isApprovalRequired ? "POS_Credit_CompleteAfterApproval" : "POS_Credit_Recover"
                    }
                    return "POS_Credit_Review"
                }()
                let iconName: String = isApprovalRequired ? "person.crop.circle.badge.checkmark" : "doc.text"
                Button { viewModel.showsCreditCheckout = true } label: {
                    Label(Language.get(titleKey, alter: nil), systemImage: iconName)
                        .font(AdminType.headlineBold).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent).tint(AdminSurface.primary)
                .disabled(viewModel.isCheckoutBusy || (viewModel.creditRecovery == nil && viewModel.creditRecoveryError == nil && (!hasItems || viewModel.hasExpiredItems || !viewModel.canIssueCredit)))
            } else {
            POSSlideToSaleButton(
                hasItems: hasItems && !viewModel.hasExpiredItems && !hasShortfall,
                isCheckoutBusy: viewModel.isCheckoutBusy,
                totalAmountText: currency(viewModel.cartTotal),
                accentColor: AdminSurface.primary,
                blockedReason: viewModel.hasExpiredItems || hasShortfall
                    ? Language.get("POS_Checkout_NeedsAttention", alter: "Review payment details") : nil,
                onSlideComplete: {
                    guard hasItems, !viewModel.isCheckoutBusy, !viewModel.hasExpiredItems, !hasShortfall else { return false }
                    if viewModel.selectedPaymentMethod == "cheque", viewModel.attachedCheque == nil {
                        isShowingScanner = true
                        return false
                    }
                    return viewModel.submitOrder(cashReceived: isCash ? tenderedAmount : nil)
                }
            )
            .id(checkoutIntentIdentity)
            }
        }
    }

    private var checkoutIntentIdentity: String {
        let lines = viewModel.cartItems.map { item in
            "\(item.id)|\(item.quantity)|\(item.quantityGroupID)|\(item.lineTotal)|\(item.unitIDs.joined(separator: ","))"
        }.joined(separator: ";")
        let customerID = viewModel.selectedCustomer?.id ?? ""
        return "\(customerID)|\(viewModel.salesChannel.rawValue)|\(viewModel.selectedPaymentMethod)|\(received)|\(lines)|\(isTrayExpanded)"
    }

    private var emptyCheckout: some View {
        HStack(spacing: 12) {
            Image(systemName: "basket").font(.system(size: 23, weight: .light)).foregroundColor(accentInk)
            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("POS_CartEmpty", alter: "Cart is empty")).font(AdminType.headlineBold)
                Text(Language.get("POS_CartEmptyCompactHint", alter: "Choose an item from the catalog to begin"))
                    .font(AdminType.footnote).foregroundColor(AdminSurface.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }

    private var customCashSheet: some View {
        let chips = [
            PPTactilePresetChip(title: Language.get("POS_ExactCash", alter: "Exact amount"), icon: "banknote.fill", action: .matchReference, tint: AdminSurface.primary),
            PPTactilePresetChip(title: "+10", action: .delta(10)),
            PPTactilePresetChip(title: "+20", action: .delta(20)),
            PPTactilePresetChip(title: "+50", action: .delta(50)),
            PPTactilePresetChip(title: "+100", action: .delta(100)),
            PPTactilePresetChip(title: Language.get("Reset", alter: "Reset"), icon: "arrow.counterclockwise", action: .zeroOut, tint: AdminSurface.secondaryText)
        ]
        let config = PPTactileNumberPadConfig(
            title: Language.get("POS_CustomCashReceivedTitle", alter: "Cash received from customer"),
            subtitle: String(format: Language.get("POS_CartTotalRequiredFormat", alter: "Amount due: %@"), currency(viewModel.cartTotal)),
            mode: .amount(currency: Language.get("QAR", alter: "QAR")),
            initialValue: received,
            referenceValue: viewModel.cartTotal,
            referenceLabel: Language.get("POS_CartTotalRequired", alter: "Amount due"),
            customChips: chips,
            primaryActionTitle: Language.get("Confirm", alter: "Confirm")
        )
        return PPTactileNumberPadSheet(config: config, onCommit: { amount in
            withAnimation(motion) {
                tenderedAmount = POSMoney.round(amount)
                isCustomTender = true
            }
            showsCustomCashSheet = false
        }, onDismiss: { showsCustomCashSheet = false })
        .environment(\.layoutDirection, layoutDirection)
    }
}

// MARK: - Slide to Sale Kinetic Slider

private struct POSSlideToSaleButton: View {
    let hasItems: Bool
    let isCheckoutBusy: Bool
    let totalAmountText: String
    let accentColor: Color
    var blockedReason: String? = nil
    /// Acceptance means submission started; only the receipt flow proves success.
    let onSlideComplete: () -> Bool

    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var scaledTrackHeight: CGFloat = 56
    private var trackHeight: CGFloat { max(56, scaledTrackHeight) }
    @GestureState private var gestureIsActive = false
    @State private var dragOffset: CGFloat = 0
    @State private var dragIntent: SaleIntent?
    @State private var dragWasInvalidated = false
    @State private var isSubmissionPending = false
    @State private var confirmationIntent: SaleIntent?

    /// A gesture or confirmation belongs to the amount and state it began with.
    /// Changes invalidate it until release, so a continuing finger cannot restart it.
    private struct SaleIntent: Equatable {
        let amount: String
        let hasItems: Bool
        let isBusy: Bool
        let isRTL: Bool
    }

    private var isRTL: Bool { layoutDirection == .rightToLeft }
    private var isSubmitting: Bool { isCheckoutBusy || isSubmissionPending }
    private var canSubmit: Bool { hasItems && !isSubmitting }
    private var currentIntent: SaleIntent {
        SaleIntent(amount: totalAmountText, hasItems: hasItems, isBusy: isCheckoutBusy, isRTL: isRTL)
    }
    private var statusText: String {
        if isSubmitting { return Language.get("POS_Submitting", alter: "جارٍ إتمام العملية...") }
        if !hasItems { return blockedReason ?? Language.get("POS_SelectItemsPrompt", alter: "اختر منتجات من الكتالوج للبدء") }
        return Language.get("POS_SlideToSale", alter: "اسحب لإتمام عملية البيع")
    }
    private var completeSaleText: String {
        Language.get("POS_CompleteSale", alter: "إتمام البيع")
    }
    private var trackColor: Color {
        hasItems ? AdminSurface.primaryText : AdminSurface.backgroundSecondary
    }
    private var trackTextColor: Color {
        hasItems ? AdminSurface.surface : AdminSurface.secondaryText
    }
    private var settleAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                confirmationButton
            } else {
                slideControl
            }
        }
        .onChange(of: totalAmountText) { _ in invalidateIntent() }
        .onChange(of: hasItems) { _ in invalidateIntent() }
        .onChange(of: layoutDirection) { _ in invalidateIntent() }
        .onChange(of: dynamicTypeSize) { _ in invalidateIntent() }
        .onChange(of: isCheckoutBusy) { busy in
            invalidateIntent()
            if !busy { isSubmissionPending = false }
        }
        .onChange(of: gestureIsActive) { active in
            guard !active else { return }
            // GestureState also resets when the system cancels a gesture, where
            // onEnded is not guaranteed to run (rotation or presentation changes).
            dragIntent = nil
            dragWasInvalidated = false
            if !isSubmitting {
                withAnimation(settleAnimation) { dragOffset = 0 }
            }
        }
        .onDisappear {
            invalidateIntent()
            dragIntent = nil
            dragWasInvalidated = false
        }
    }

    /// Large text keeps its full intrinsic height and uses the system's deliberate
    /// confirmation action instead of requiring a precise horizontal gesture.
    private var confirmationButton: some View {
        Button {
            guard canSubmit else { return }
            let intent = currentIntent
            confirmationIntent = intent
            promptAccessibilitySaleConfirmation(intent: intent)
        } label: {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(canSubmit ? completeSaleText : statusText)
                        .font(AdminType.headlineBold)
                    if hasItems && !isSubmitting {
                        Text(totalAmountText)
                            .font(AdminType.bodyBold)
                            .monospacedDigit()
                            .environment(\.layoutDirection, .leftToRight)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

                if isSubmitting {
                    ProgressView().tint(trackTextColor)
                } else if hasItems {
                    Image(systemName: isRTL ? "arrow.left" : "arrow.right")
                        .font(.system(size: 22, weight: .semibold))
                }
            }
            .foregroundStyle(trackTextColor)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(trackColor, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit)
    }

    private func promptAccessibilitySaleConfirmation(intent: SaleIntent) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let title = Language.get("POS_ConfirmSaleTitle", alter: "تأكيد البيع")
        let message = String(
            format: Language.get("POS_ConfirmSaleAmount_FMT", alter: "إتمام البيع بمبلغ %@؟"),
            intent.amount
        )
        PPAlertHelper.showConfirmation(
            in: nil,
            title: title,
            subtitle: message,
            confirmButton: completeSaleText,
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "checkmark.seal.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm, self.confirmationIntent == intent else {
                    self.confirmationIntent = nil
                    return
                }
                self.commitSale(intent: intent, completedOffset: 0)
                self.confirmationIntent = nil
            },
            cancelBlock: {
                self.confirmationIntent = nil
            }
        )
    }

    private var slideControl: some View {
        GeometryReader { geometry in
            let inset: CGFloat = 6
            let knobDiameter = trackHeight - inset * 2
            let maxSlide = max(0, geometry.size.width - knobDiameter - inset * 2)

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackColor)

                if hasItems && dragOffset > 0 {
                    Capsule(style: .continuous)
                        .fill(accentColor.opacity(0.18))
                        .frame(width: min(geometry.size.width, knobDiameter + inset * 2 + dragOffset))
                        .accessibilityHidden(true)
                }

                Text(statusText)
                    .font(AdminType.calloutBold)
                    .foregroundStyle(trackTextColor)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, knobDiameter + inset * 2 + 2)
                    .opacity(reduceMotion || maxSlide == 0 ? 1 : max(0, 1 - Double(dragOffset / maxSlide) * 2.4))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(true)

                ZStack {
                    Circle()
                        .fill(hasItems ? accentColor : AdminSurface.hairline)
                    if isSubmitting {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: isRTL ? "arrow.left" : "arrow.right")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(hasItems ? Color.white : AdminSurface.secondaryText)
                    }
                }
                .frame(width: knobDiameter, height: knobDiameter)
                .contentShape(Circle())
                .padding(.leading, inset)
                .offset(x: isRTL ? -dragOffset : dragOffset)
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .updating($gestureIsActive) { _, active, _ in active = true }
                        .onChanged { value in
                            guard canSubmit, maxSlide > 0, !dragWasInvalidated else { return }
                            if dragIntent == nil {
                                dragIntent = currentIntent
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                            guard dragIntent == currentIntent else {
                                invalidateIntent()
                                return
                            }
                            let distance = isRTL ? -value.translation.width : value.translation.width
                            dragOffset = min(maxSlide, max(0, distance))
                        }
                        .onEnded { _ in
                            let intent = dragIntent
                            let mayCommit = !dragWasInvalidated && maxSlide > 0 && dragOffset >= maxSlide * 0.88
                            dragIntent = nil
                            dragWasInvalidated = false
                            if mayCommit, let intent {
                                commitSale(intent: intent, completedOffset: maxSlide)
                            } else {
                                withAnimation(settleAnimation) { dragOffset = 0 }
                            }
                        }
                )
            }
            .frame(height: trackHeight)
            .clipShape(Capsule(style: .continuous))
            .accessibilityRepresentation {
                // A native Button exposes the same guarded action to VoiceOver,
                // Switch Control and AssistiveTouch without requiring a drag.
                Button {
                    guard canSubmit else { return }
                    let intent = currentIntent
                    confirmationIntent = intent
                    promptAccessibilitySaleConfirmation(intent: intent)
                } label: {
                    Text(canSubmit ? completeSaleText : statusText)
                }
                .accessibilityValue(hasItems ? totalAmountText : "")
                .accessibilityHint(canSubmit
                    ? Language.get("POS_ReviewSale_Hint", alter: nil)
                    : "")
                .disabled(!canSubmit)
            }
            .onChange(of: geometry.size.width) { _ in invalidateIntent() }
        }
        .frame(height: trackHeight)
    }

    private func commitSale(intent: SaleIntent, completedOffset: CGFloat) {
        guard canSubmit, intent == currentIntent else {
            withAnimation(settleAnimation) { dragOffset = 0 }
            return
        }
        // Lock synchronously before invoking the parent. Repeated accessibility
        // activation and subsequent drag callbacks cannot start a second request.
        isSubmissionPending = true
        withAnimation(settleAnimation) { dragOffset = completedOffset }
        if !onSlideComplete() {
            isSubmissionPending = false
            withAnimation(settleAnimation) { dragOffset = 0 }
        }
    }

    private func invalidateIntent() {
        if dragIntent != nil { dragWasInvalidated = true }
        confirmationIntent = nil
        withAnimation(settleAnimation) { dragOffset = 0 }
    }
}

// MARK: - POS Custom Cash Received Sheet

private struct POSCustomCashSheet: View {
    let cartTotal: Double
    let initialAmount: Double?
    let currency: (Double) -> String
    let onConfirm: (Double) -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var inputText: String = ""
    @FocusState private var isFieldFocused: Bool

    private var emeraldColor: Color { Color(red: 0.06, green: 0.72, blue: 0.51) }

    private var parsedAmount: Double {
        POSMoney.parse(inputText)
    }

    private var changeAmount: Double {
        max(0, POSMoney.round(parsedAmount - cartTotal))
    }

    /// Whether the entered tender covers the sale.
    ///
    /// Compared through `POSMoney` so this gate agrees exactly with the
    /// model-side check in `submitOrder`. Raw `>=` on unrounded doubles could
    /// disable Confirm for a tender the operator correctly typed as the
    /// displayed total, with nothing on screen explaining why.
    private var coversTotal: Bool {
        POSMoney.matches(parsedAmount, cartTotal) || POSMoney.round(parsedAmount) > cartTotal
    }

    /// An empty field means "exact change", which is always valid.
    private var isTenderValid: Bool {
        parsedAmount <= 0 || coversTotal
    }

    private var cashConfirmation: some View {
                    // Confirm Button
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        let finalAmount = parsedAmount > 0 ? POSMoney.round(parsedAmount) : cartTotal
                        onConfirm(finalAmount)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .bold))
                            Text(Language.get("Confirm", alter: "تأكيد"))
                                .font(AdminType.calloutBold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .foregroundColor(.white)
                        .background(
                            isTenderValid ? emeraldColor : Color.gray.opacity(0.6),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                    }
                    .disabled(!isTenderValid)
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    // Cart Total Summary Banner
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(AdminSurface.primary.opacity(0.12))
                                .frame(width: 44, height: 44)
                            Image(systemName: "banknote.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(AdminSurface.primary)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(Language.get("POS_CartTotalRequired", alter: "إجمالي السلة المطلوب"))
                                .font(AdminType.caption1)
                                .foregroundColor(AdminSurface.secondaryText)
                            Text(currency(cartTotal))
                                .font(Font.custom("Beiruti-Bold", size: 22, relativeTo: .title3))
                                .foregroundColor(AdminSurface.primaryText)
                                .monospacedDigit()
                        }

                        Spacer()
                    }
                    .padding(14)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))

                    // Custom Amount Input Card
                    VStack(alignment: .leading, spacing: 8) {
                        Text(Language.get("POS_CustomCashReceivedTitle", alter: "المبلغ المستلم من العميل"))
                            .font(AdminType.captionBold)
                            .foregroundColor(AdminSurface.secondaryText)

                        HStack(spacing: 10) {
                            Image(systemName: "hand.raised.square.fill")
                                .font(.system(size: 20))
                                .foregroundColor(emeraldColor)

                            TextField(String(format: "%.2f", cartTotal), text: $inputText)
                                .font(Font.custom("Beiruti-Bold", size: 28, relativeTo: .title2))
                                .keyboardType(.decimalPad)
                                .foregroundColor(AdminSurface.primaryText)
                                .multilineTextAlignment(Language.isRTL() ? .trailing : .leading)
                                .focused($isFieldFocused)

                            Text(Language.get("QAR", alter: "ر.ق"))
                                .font(AdminType.calloutBold)
                                .foregroundColor(AdminSurface.secondaryText)

                            if !inputText.isEmpty {
                                Button {
                                    inputText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundColor(AdminSurface.secondaryText)
                                }
                                .accessibilityLabel(Language.get("POS_A11y_ClearAmount", alter: "مسح المبلغ"))
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(parsedAmount > 0 ? emeraldColor.opacity(0.60) : AdminSurface.hairline, lineWidth: parsedAmount > 0 ? 1.5 : 1.0)
                        )
                    }

                    // Quick Increment Buttons (+10, +20, +50, +100)
                    HStack(spacing: 8) {
                        ForEach([10, 20, 50, 100], id: \.self) { increment in
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                let current = parsedAmount > 0 ? parsedAmount : cartTotal
                                let newAmount = current + Double(increment)
                                inputText = String(format: "%.2f", newAmount)
                            } label: {
                                Text("+\(increment)")
                                    .font(AdminType.captionBold)
                                    .frame(maxWidth: .infinity)
                                    .frame(minHeight: 44)
                                    .foregroundColor(AdminSurface.primaryText)
                                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(AdminSurface.hairline, lineWidth: 0.5)
                                    )
                            }
                        }
                    }

                    // Live Change Due or Shortfall Status
                    if parsedAmount > 0 {
                        if coversTotal {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.counterclockwise.circle.fill")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(emeraldColor)

                                Text(Language.get("POS_CustomerChangeDue", alter: "الباقي للعميل:"))
                                    .font(AdminType.calloutBold)
                                    .foregroundColor(AdminSurface.primaryText)

                                Spacer()

                                Text(currency(changeAmount))
                                    .font(Font.custom("Beiruti-Bold", size: 22, relativeTo: .title3))
                                    .foregroundColor(emeraldColor)
                                    .monospacedDigit()
                            }
                            .padding(12)
                            .background(emeraldColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(emeraldColor.opacity(0.35), lineWidth: 0.8)
                            )
                        } else {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(Color.orange)

                                Text(Language.get("POS_CashShortfall", alter: "المبلغ أقل من المطلوب:"))
                                    .font(AdminType.caption1)
                                    .foregroundColor(AdminSurface.secondaryText)

                                Spacer()

                                Text(currency(POSMoney.round(cartTotal - parsedAmount)))
                                    .font(AdminType.captionBold)
                                    .foregroundColor(Color.orange)
                                    .monospacedDigit()
                            }
                            .padding(10)
                            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }

                }
                .padding(AdminSpacing.screenMargin)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                cashConfirmation
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(AdminSurface.surface)
            }
            .background(AdminSurface.background.ignoresSafeArea())
            .navigationTitle(Language.get("POS_CustomCashTitle", alter: "مبلغ نقدي مخصص"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(Language.get("POS_CustomCashTitle", alter: "مبلغ نقدي مخصص"))
                        .font(PPBrandFont.bold(18, relativeTo: .headline))
                        .foregroundStyle(AdminSurface.primaryText)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        onDismiss()
                    } label: {
                        Text(Language.get("Close", alter: "إغلاق"))
                            .font(AdminType.calloutBold)
                            .foregroundColor(AdminSurface.primary)
                    }
                }
            }
            .onAppear {
                if let initial = initialAmount, initial > 0 {
                    if initial.truncatingRemainder(dividingBy: 1) == 0 {
                        inputText = String(format: "%.2f", initial)
                    } else {
                        inputText = String(format: "%.2f", initial)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    isFieldFocused = true
                }
            }
        }
        .posSingleColumnEditor()
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }
}

    // MARK: - Add Product Sheet (preserved)

    private var itemPickerSheet: some View {
        NavigationView {
            VStack(spacing: 0) {
                AdminSearchField(
                    text: $viewModel.searchText,
                    placeholder: Language.get("POS_Search_Items", alter: "ابحث عن منتج...")
                )
                .padding()

                ScrollView {
                    LazyVStack(spacing: AdminSpacing.sm) {
                        ForEach(viewModel.searchResults, id: \.accessoryID) { accessory in
                            Button {
                                showsItemPicker = false
                                if accessory.pos_isIndividuallyTrackedLivePet {
                                    // Same live-pet contract as the catalog rail.
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                        openUnitPicker(for: accessory)
                                    }
                                } else {
                                    viewModel.addToCart(accessory)
                                    pulseCart()
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(accessory.name)
                                                .font(AdminType.calloutBold)
                                                .foregroundColor(AdminSurface.primaryText)

                                            if accessory.pos_hasRealColor, let color = accessory.pos_variantColor {
                                                searchResultColorBadge(for: color)
                                            } else if accessory.belongsToVariantFamily || accessory.isVariant {
                                                searchResultDimensionBadge(for: accessory)
                                            }
                                        }
                                        let branchStock = accessory.pos_branchStock()
                                        Text(stockLabel(for: accessory))
                                            .font(AdminType.caption2)
                                            .foregroundColor(
                                                branchStock > 0 ? AdminSurface.secondaryText : .red
                                            )
                                    }
                                    Spacer()
                                    Text(formatCurrency(accessory.pos_canonicalUnitPrice))
                                        .font(AdminType.calloutBold)
                                        .foregroundColor(AdminSurface.primaryText)
                                }
                                .padding(.horizontal, AdminSpacing.base)
                                .frame(minHeight: AdminTouchTarget.minimum)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PlainButtonStyle())
                            .disabled(!accessory.pos_isSellable)

                            if accessory.accessoryID != viewModel.searchResults.last?.accessoryID {
                                Divider().background(AdminSurface.hairline)
                                    .padding(.leading, AdminSpacing.base)
                            }
                        }
                    }
                    .padding(.vertical, AdminSpacing.sm)
                }
            }
            .background(AdminSurface.background)
            .navigationTitle(Language.get("POS_QuickSearch", alter: "البحث السريع"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(Language.get("POS_QuickSearch", alter: "البحث السريع"))
                        .font(PPBrandFont.bold(18, relativeTo: .headline))
                        .foregroundStyle(AdminSurface.primaryText)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(Language.get("Cancel", alter: "إلغاء")) {
                        showsItemPicker = false
                    }
                }
            }
        }
        .posSingleColumnEditor()
    }

    @ViewBuilder
    private func searchResultColorBadge(for color: PPAccessoryVariantColor) -> some View {
        HStack(spacing: 3) {
            Circle()
                .fill(Color(uiColor: color.uiColor))
                .frame(width: 9, height: 9)
                .overlay(
                    Circle().stroke(color.requiresContrastBorder ? Color.gray.opacity(0.3) : Color.white.opacity(0.3), lineWidth: 0.75)
                )
            Text(color.localizedName)
                .font(AdminType.caption2Bold)
                .foregroundColor(AdminSurface.secondaryText)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(AdminSurface.fieldBackground, in: Capsule())
    }

    @ViewBuilder
    private func searchResultDimensionBadge(for accessory: PetAccessory) -> some View {
        HStack(spacing: 3) {
            if !accessory.pos_variantShortBadge.isEmpty {
                Text(accessory.pos_variantShortBadge)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundColor(AdminSurface.primary)
            } else {
                Image(systemName: accessory.pos_variantDimension.sfSymbolName)
                    .font(.system(size: 9))
                    .foregroundColor(AdminSurface.secondaryText)
            }
            Text(accessory.pos_variantDisplayName)
                .font(AdminType.caption2Bold)
                .foregroundColor(AdminSurface.secondaryText)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(AdminSurface.fieldBackground, in: Capsule())
    }

    // MARK: - POS Apex Animal Registry Sheet (Reimagined Exact Animal Selection)

    private var exactAnimalPickerSheet: some View {
        POSApexAnimalRegistrySheet(
            unitPicker: unitPicker,
            searchQuery: $animalSearchQuery,
            currency: { formatCurrency($0) },
            onConfirm: {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                confirmUnitSelection()
            },
            onClose: {
                unitPicker.close()
            }
        )
    }

    // MARK: - POS Color Variant Picker Sheet

    private var variantPickerSheet: some View {
        POSVariantPickerSheet(
            variantPicker: variantPicker,
            viewModel: viewModel,
            currency: { formatCurrency($0) },
            onSelectSellUnit: { accessory, selectedGroupID in
                pendingVariantHandoff = .sellUnit(accessory, selectedGroupID)
                variantPicker.close()
            },
            onSelectExactAnimal: { accessory in
                pendingVariantHandoff = .exactAnimal(accessory)
                variantPicker.close()
            },
            onClose: {
                pendingVariantHandoff = nil
                variantPicker.close()
            }
        )
    }

    private func completeVariantPickerHandoff() {
        guard let handoff = pendingVariantHandoff else { return }
        pendingVariantHandoff = nil
        guard !viewModel.isCheckoutBusy, !viewModel.isSaleExplicitlyDenied else { return }
        switch handoff {
        case .sellUnit(let accessory, let groupID):
            openSellUnitPicker(for: accessory, selectedGroupID: groupID)
        case .exactAnimal(let accessory):
            openUnitPicker(for: accessory)
        }
    }

    // MARK: - POS Sell Unit Picker Sheet

    private var sellUnitPickerSheet: some View {
        POSSellUnitPickerSheet(
            state: sellUnitPicker,
            viewModel: viewModel,
            currency: { formatCurrency($0) },
            onClose: {
                sellUnitPicker.close()
            }
        )
    }

    // MARK: - Helpers

    private func formatCurrency(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "QAR"
        formatter.locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA")
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f %@", value, Language.get("QAR", alter: "ر.ق"))
    }

    private func stockLabel(for accessory: PetAccessory) -> String {
        let stockTitle = Language.get("Stock", alter: "المخزون")
        let branchStock = accessory.pos_branchStock()
        return "\(stockTitle): \(branchStock)"
    }
}

// MARK: - POS Sell Unit Picker Sheet Component

private struct POSSellUnitPickerSheet: View {
    @ObservedObject var state: POSSellUnitPickerState
    @ObservedObject var viewModel: POSFastSellViewModel
    let currency: (Double) -> String
    let onClose: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var product: PetAccessory? { state.product }
    private var channel: POSSalesChannel { viewModel.salesChannel }

    private var eligibleGroups: [POSQuantityGroupInfo] {
        guard let product = product else { return [] }
        return product.pos_eligibleQuantityGroups(for: channel)
    }

    private var activeGroup: POSQuantityGroupInfo? {
        state.selectedGroup ?? eligibleGroups.first
    }

    private var branchStock: Int {
        guard let product = product else { return 0 }
        return product.pos_branchStock()
    }

    private var otherCartLinesBaseUnits: Int {
        guard let product = product else { return 0 }
        return viewModel.cartItems
            .filter { $0.accessory.accessoryID == product.accessoryID && $0.id != state.cartItemID }
            .reduce(into: 0) { $0 += $1.baseUnitQuantity }
    }

    private var remainingBaseUnits: Int {
        max(0, branchStock - otherCartLinesBaseUnits)
    }

    private var maxSelectableQuantity: Int {
        guard let group = activeGroup else { return 0 }
        let perGroup = max(1, group.unitsPerGroup)
        return remainingBaseUnits / perGroup
    }

    private var currentGroupUnitPrice: Double {
        guard let group = activeGroup else { return 0.0 }
        if channel == .wholesale {
            return group.wholesalePrice > 0 ? group.wholesalePrice : (product?.pos_wholesalePrice() ?? 0.0)
        }
        return group.retailPrice > 0 ? group.retailPrice : (product?.pos_canonicalUnitPrice ?? 0.0)
    }

    private var subtotal: Double {
        currentGroupUnitPrice * Double(state.quantity)
    }

    private var isStockSufficient: Bool {
        guard let group = activeGroup else { return false }
        let requested = state.quantity * max(1, group.unitsPerGroup)
        return requested <= remainingBaseUnits && state.quantity > 0 && maxSelectableQuantity > 0
    }

    private var unitList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                unitChoices
                unitQuantity
            }
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var unitChoices: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Section Subtitle
            Text(Language.get("POS_SelectSellUnit_Subtitle", alter: "اختر وحدة البيع المطلوبة لهذا الصنف"))
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)
                .padding(.top, 4)

            // Units List
            VStack(spacing: 10) {
                ForEach(eligibleGroups) { group in
                    let isSelected = (activeGroup?.id == group.id)
                    let groupStock = remainingBaseUnits / max(1, group.unitsPerGroup)
                    let groupPrice = (channel == .wholesale)
                        ? (group.wholesalePrice > 0 ? group.wholesalePrice : (product?.pos_wholesalePrice() ?? 0.0))
                        : (group.retailPrice > 0 ? group.retailPrice : (product?.pos_canonicalUnitPrice ?? 0.0))

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        state.selectedGroup = group
                        let maxForThis = remainingBaseUnits / max(1, group.unitsPerGroup)
                        if state.quantity > maxForThis && maxForThis > 0 {
                            state.quantity = maxForThis
                        }
                    } label: {
                        HStack(spacing: 12) {
                            // Unit Icon Squircle
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isSelected ? AdminSurface.primary.opacity(0.12) : AdminSurface.fieldBackground)
                                    .frame(width: 40, height: 40)

                                Image(systemName: group.unitsPerGroup > 1 ? "shippingbox.fill" : "circle.grid.2x1.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(isSelected ? AdminSurface.primary : AdminSurface.secondaryText)
                            }

                            // Names & Packaging Description
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(group.localizedName)
                                        .font(AdminType.headlineBold)
                                        .foregroundColor(AdminSurface.primaryText)

                                    if group.unitsPerGroup > 1 {
                                        Text(String(format: Language.get("POS_Unit_Pieces_Format", alter: "%d قطعة"), group.unitsPerGroup))
                                            .font(Font.custom("Beiruti-Bold", size: 11))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(AdminSurface.primary.opacity(0.12), in: Capsule())
                                            .foregroundColor(AdminSurface.primary)
                                    } else {
                                        Text(Language.get("POS_Unit_SinglePiece", alter: "قطعة واحدة"))
                                            .font(Font.custom("Beiruti-Bold", size: 11))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(AdminSurface.fieldBackground, in: Capsule())
                                            .foregroundColor(AdminSurface.secondaryText)
                                    }

                                    if (channel == .retail && group.defaultForRetail) {
                                        Text(Language.get("POS_Unit_DefaultForRetail", alter: "افتراضي"))
                                            .font(Font.custom("Beiruti-Bold", size: 10))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.blue.opacity(0.12), in: Capsule())
                                            .foregroundColor(Color.blue)
                                    } else if (channel == .wholesale && group.defaultForWholesale) {
                                        Text(Language.get("POS_Unit_DefaultForWholesale", alter: "افتراضي للجملة"))
                                            .font(Font.custom("Beiruti-Bold", size: 10))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(Color.teal.opacity(0.12), in: Capsule())
                                            .foregroundColor(Color.teal)
                                    }
                                }

                                HStack(spacing: 6) {
                                    if groupStock > 0 {
                                        Text(String(format: Language.get("POS_Unit_AvailablePackages_Format", alter: "%d متاح"), groupStock))
                                            .font(AdminType.caption)
                                            .foregroundColor(Color(red: 0.1, green: 0.72, blue: 0.45))
                                    } else {
                                        Text(Language.get("POS_UnitOutOfStock", alter: "نفد من المخزون"))
                                            .font(AdminType.captionBold)
                                            .foregroundColor(.red)
                                    }

                                    if !group.barcode.isEmpty {
                                        Text("• " + group.barcode)
                                            .font(.system(size: 10, design: .monospaced))
                                            .foregroundColor(AdminSurface.secondaryText)
                                    }
                                }
                            }

                            Spacer()

                            // Price & Selection Indicator
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(currency(groupPrice))
                                    .font(AdminType.calloutBold)
                                    .foregroundColor(AdminSurface.primaryText)

                                if group.unitsPerGroup > 1 {
                                    Text(String(format: Language.get("POS_Unit_PricePerPiece_Format", alter: "(%.2f ر.ق / قطعة)"), groupPrice / Double(group.unitsPerGroup)))
                                        .font(Font.custom("Beiruti-Regular", size: 11))
                                        .foregroundColor(AdminSurface.secondaryText)
                                }
                            }

                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(isSelected ? AdminSurface.primary : AdminSurface.hairline)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(isSelected ? AdminSurface.primary.opacity(0.06) : AdminSurface.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(isSelected ? AdminSurface.primary : AdminSurface.hairline, lineWidth: isSelected ? 2 : 1)
                        )
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
        }
    }

    @ViewBuilder
    private var unitQuantity: some View {
        // Quantity Card
        if let group = activeGroup {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Language.get("Quantity", alter: "الكمية"))
                            .font(AdminType.subheadlineBold)
                            .foregroundColor(AdminSurface.primaryText)

                        if group.unitsPerGroup > 1 {
                            Text(String(format: Language.get("POS_SelectedUnitsCount_Format", alter: "%d وحدة = %d قطعة"), state.quantity, state.quantity * group.unitsPerGroup))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(AdminSurface.primary)
                        }
                    }

                    Spacer()

                    // Stepper
                    HStack(spacing: 8) {
                        Button {
                            if state.quantity > 1 {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                state.quantity -= 1
                            }
                        } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(state.quantity > 1 ? AdminSurface.primary : AdminSurface.secondaryText.opacity(0.4))
                                .frame(width: 34, height: 34)
                                .background(AdminSurface.fieldBackground, in: Circle())
                        }
                        .disabled(state.quantity <= 1)

                        Text("\(state.quantity)")
                            .font(AdminType.headlineBold)
                            .foregroundColor(AdminSurface.primaryText)
                            .monospacedDigit()
                            .frame(minWidth: 36, alignment: .center)

                        Button {
                            if state.quantity < maxSelectableQuantity {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                state.quantity += 1
                            } else {
                                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                            }
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(state.quantity < maxSelectableQuantity ? .white : .white.opacity(0.5))
                                .frame(width: 34, height: 34)
                                .background(state.quantity < maxSelectableQuantity ? AdminSurface.primary : AdminSurface.control, in: Circle())
                        }
                        .disabled(state.quantity >= maxSelectableQuantity)
                    }
                    .padding(4)
                    .background(AdminSurface.fieldBackground.opacity(0.5), in: Capsule())
                }

                // Quick presets
                HStack(spacing: 8) {
                    presetButton(title: "+1", delta: 1)
                    presetButton(title: "+2", delta: 2)
                    presetButton(title: "+5", delta: 5)
                    if maxSelectableQuantity > 0 {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            state.quantity = maxSelectableQuantity
                        } label: {
                            Text(String(format: Language.get("Max_Stock_Format", alter: "كامل المخزون (%d)"), maxSelectableQuantity))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(AdminSurface.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(AdminSurface.primary.opacity(0.10), in: Capsule())
                        }
                    }
                }

                if !isStockSufficient {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.red)
                        Text(String(format: Language.get("POS_InsufficientBranchStockForUnit", alter: "المخزون المتاح في الفرع لا يكفي (%d قطعة)."), remainingBaseUnits))
                            .font(AdminType.captionBold)
                            .foregroundColor(.red)
                    }
                }

                if let err = state.errorMessage {
                    Text(err)
                        .font(AdminType.captionBold)
                        .foregroundColor(.red)
                }
            }
            .padding(14)
            .background(AdminSurface.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AdminSurface.hairline, lineWidth: 1)
            )
        }
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Header Banner
                if let product = product {
                    HStack(spacing: 12) {
                        POSCatalogThumbnail(accessory: product)
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(AdminSurface.hairline, lineWidth: 1)
                            )

                        VStack(alignment: .leading, spacing: 3) {
                            Text(product.name)
                                .font(AdminType.headlineBold)
                                .foregroundColor(AdminSurface.primaryText)
                                .lineLimit(2)

                            HStack(spacing: 8) {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(remainingBaseUnits > 0 ? Color(red: 0.1, green: 0.72, blue: 0.45) : Color.red)
                                        .frame(width: 6, height: 6)
                                    Text(String(format: Language.get("POS_Unit_AvailableStock_Format", alter: "المخزون المتاح: %d قطعة"), remainingBaseUnits))
                                        .font(AdminType.captionBold)
                                        .foregroundColor(remainingBaseUnits > 0 ? AdminSurface.secondaryText : Color.red)
                                }

                                if let color = product.pos_variantColor {
                                    HStack(spacing: 3) {
                                        Circle()
                                            .fill(Color(uiColor: color.uiColor))
                                            .frame(width: 8, height: 8)
                                        Text(color.localizedName)
                                            .font(AdminType.caption2Bold)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(AdminSurface.fieldBackground, in: Capsule())
                                    .foregroundColor(AdminSurface.primaryText)
                                }
                            }
                        }

                        Spacer()
                    }
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.vertical, 10)
                    .background(AdminSurface.surface)

                    Divider().background(AdminSurface.hairline)
                }

                if UIDevice.current.userInterfaceIdiom == .pad {
                    GeometryReader { bounds in
                        if bounds.size.width >= 750 && dynamicTypeSize < .xxLarge {
                            HStack(alignment: .top, spacing: 0) {
                                ScrollView { unitChoices.padding(16) }
                                ScrollView { unitQuantity.padding(16) }
                                    .frame(width: min(408, bounds.size.width * 0.47))
                            }
                            .frame(maxWidth: 1024)
                            .frame(maxWidth: .infinity)
                        } else {
                            unitList
                        }
                    }
                } else {
                    unitList
                }

                // Bottom Action Bar
                VStack(spacing: 10) {
                    Divider().background(AdminSurface.hairline)

                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Language.get("Subtotal", alter: "المجموع الفرعي"))
                                .font(AdminType.caption)
                                .foregroundColor(AdminSurface.secondaryText)
                            Text(currency(subtotal))
                                .font(AdminType.title3Bold)
                                .foregroundColor(AdminSurface.primaryText)
                                .monospacedDigit()
                        }

                        Spacer()

                        Button {
                            confirmSelection()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: state.isEditingCartItem ? "arrow.triangle.2.circlepath" : "cart.badge.plus")
                                    .font(.system(size: 15, weight: .bold))

                                Text(state.isEditingCartItem
                                    ? String(format: Language.get("POS_UpdateCart_WithUnit_Format", alter: "تحديث السلة • %@"), currency(subtotal))
                                    : String(format: Language.get("POS_AddToCart_WithUnit_Format", alter: "إضافة إلى السلة • %@"), currency(subtotal)))
                                    .font(AdminType.headlineBold)
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 14)
                            .background(isStockSufficient ? AdminSurface.primary : AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .disabled(!isStockSufficient)
                    }
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.bottom, 10)
                }
                .background(AdminSurface.surface)
            }
            .background(AdminSurface.background)
            .navigationTitle(Language.get("POS_SelectSellUnit_Title", alter: "وحدات ومجموعات البيع"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(Language.get("POS_SelectSellUnit_Title", alter: "وحدات ومجموعات البيع"))
                        .font(PPBrandFont.bold(18, relativeTo: .headline))
                        .foregroundStyle(AdminSurface.primaryText)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        onClose()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }
            }
        }
        .posSingleColumnEditor()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    private func presetButton(title: String, delta: Int) -> some View {
        Button {
            let next = state.quantity + delta
            if next <= maxSelectableQuantity {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                state.quantity = next
            } else if maxSelectableQuantity > 0 {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                state.quantity = maxSelectableQuantity
            }
        } label: {
            Text(title)
                .font(AdminType.caption2Bold)
                .foregroundColor(AdminSurface.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AdminSurface.fieldBackground, in: Capsule())
        }
    }

    private func confirmSelection() {
        guard let product = product, let group = activeGroup else { return }
        let qty = state.quantity
        let perGroup = max(1, group.unitsPerGroup)
        let requested = qty * perGroup

        guard requested <= remainingBaseUnits else {
            state.errorMessage = String(
                format: Language.get("POS_InsufficientBranchStockForUnit", alter: "المخزون المتاح في الفرع لا يكفي (%d قطعة)."),
                remainingBaseUnits
            )
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }

        if let cartID = state.cartItemID {
            let updated = viewModel.updateCartItemUnit(cartItemID: cartID, newGroup: group, newQuantity: qty)
            if updated {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                state.close()
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        } else {
            let added = viewModel.addToCart(product, group: group, quantity: qty)
            if added {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                state.close()
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }
}

// MARK: - POS Variant Selection

/// Presentation-only projection. Inventory stays in base units; the cart counter
/// keeps its existing sell-group meaning. Add still validates in the view model.
@MainActor
private struct POSVariantOptionPresentation {
    let member: PetAccessory
    let cartBaseUnits: Int
    let salesChannel: POSSalesChannel
    var preferredGroupID: String? = nil

    var remainingStock: Int { max(0, member.pos_branchStock() - cartBaseUnits) }
    var hasMultipleSellUnits: Bool { member.pos_hasMultipleSellUnits(for: salesChannel) }
    var defaultGroup: POSQuantityGroupInfo? {
        if let preferredGroupID,
           let group = member.pos_eligibleQuantityGroups(for: salesChannel).first(where: { $0.id == preferredGroupID }) {
            return group
        }
        return salesChannel == .wholesale ? member.pos_defaultWholesaleGroup() : member.pos_defaultRetailGroup()
    }
    var price: Double {
        guard let group = defaultGroup else { return 0 }
        if salesChannel == .wholesale { return group.wholesalePrice }
        return group.retailPrice > 0 ? group.retailPrice : member.pos_canonicalUnitPrice
    }
    var priceGroupName: String? {
        guard let group = defaultGroup, group.unitsPerGroup > 1 || hasMultipleSellUnits else { return nil }
        return group.localizedName
    }
    var isAvailable: Bool {
        guard member.pos_isSellable,
              salesChannel != .wholesale || member.pos_supportsWholesale,
              let group = defaultGroup else { return false }
        if hasMultipleSellUnits {
            return member.pos_eligibleQuantityGroups(for: salesChannel)
                .contains { max(1, $0.unitsPerGroup) <= remainingStock }
        }
        return max(1, group.unitsPerGroup) <= remainingStock
    }
    var stockText: String {
        if salesChannel == .wholesale && !member.pos_supportsWholesale {
            return String(format: Language.get("POS_Wholesale_Not_Supported_For_Product", alter: nil), member.name)
        }
        return remainingStock > 0
            ? String(format: Language.get("POS_RemainingStockFormat", alter: nil), remainingStock)
            : Language.get("POS_OutOfStock", alter: nil)
    }
    var unavailableHint: String {
        if !member.pos_isSellable { return Language.get("POS_ItemUnavailable", alter: nil) }
        if salesChannel == .wholesale && !member.pos_supportsWholesale { return stockText }
        return String(format: Language.get("POS_InsufficientBranchStockForUnit", alter: nil), remainingStock)
    }
}

private struct POSVariantPickerSheet: View {
    @ObservedObject var variantPicker: POSVariantPickerState
    @ObservedObject var viewModel: POSFastSellViewModel
    let currency: (Double) -> String
    let onSelectSellUnit: (PetAccessory, String?) -> Void
    let onSelectExactAnimal: (PetAccessory) -> Void
    let onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var actionError: String?
    @ScaledMetric(relativeTo: .body) private var optionHeightBudget: CGFloat = 122

    private var cartBaseUnits: [String: Int] {
        viewModel.cartItems.reduce(into: [:]) { totals, item in
            totals[item.accessory.accessoryID, default: 0] += item.baseUnitQuantity
        }
    }

    private var detents: Set<PresentationDetent> {
        if dynamicTypeSize >= .xxxLarge || verticalSizeClass == .compact { return [.large] }
        let height = min(660, max(360, 200 + CGFloat(variantPicker.members.count) * optionHeightBudget))
        return [.height(height), .large]
    }

    var body: some View {
        Group {
            if UIDevice.current.userInterfaceIdiom == .pad {
                pickerContent
            } else {
                pickerContent
                    .presentationDetents(detents)
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(30)
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .accessibilityIdentifier("admin.pos.variants")
    }

    private var pickerContent: some View {
        VStack(spacing: 0) {
            sheetHeader
            if UIDevice.current.userInterfaceIdiom == .pad {
                GeometryReader { bounds in
                    let compare = bounds.size.width >= 590 && !variantPicker.members.isEmpty
                        && dynamicTypeSize < .xxLarge && variantPicker.primaryAccessory != nil
                    HStack(alignment: .top, spacing: 0) {
                        if compare, let primary = variantPicker.primaryAccessory {
                            ScrollView {
                                productOverview(primary, comparing: true)
                                    .padding(16)
                            }
                            .frame(width: min(268, bounds.size.width * 0.33))
                            Divider().accessibilityHidden(true)
                        }
                        variantScroller(comparesSideBySide: compare)
                    }
                    .frame(maxWidth: 940)
                    .frame(maxWidth: .infinity)
                }
            } else {
                variantScroller(comparesSideBySide: false)
            }
        }
        .background(AdminSurface.background)
    }

    @ViewBuilder
    private var variantChoices: some View {
        if viewModel.isSaleExplicitlyDenied {
            Label(Language.get("POS_CheckoutPermissionDenied", alter: nil), systemImage: "lock.fill")
                .font(PPBrandFont.medium(size: 14, relativeTo: .subheadline))
                .foregroundStyle(AdminSurface.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let actionError {
            Label(actionError, systemImage: "exclamationmark.circle.fill")
                .font(PPBrandFont.medium(size: 14, relativeTo: .subheadline))
                .foregroundStyle(AdminSurface.danger)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("admin.pos.variants.error")
        }
        if variantPicker.members.isEmpty {
            emptyState
        } else {
            optionList
        }
    }

    private func variantScroller(comparesSideBySide: Bool) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !comparesSideBySide, let primary = variantPicker.primaryAccessory {
                        productOverview(primary, comparing: UIDevice.current.userInterfaceIdiom == .pad && dynamicTypeSize < .xxLarge)
                    }
                    variantChoices
                }
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .task(id: variantPicker.focusedAccessoryID) {
                guard let target = variantPicker.focusedAccessoryID else { return }
                // Native lazy rows need one layout pass. View-owned work is
                // cancelled on dismissal or when the target changes.
                do { try await Task.sleep(nanoseconds: 100_000_000) }
                catch { return }
                guard !Task.isCancelled,
                      variantPicker.focusedAccessoryID == target,
                      let matchedMember = variantPicker.members.first(where: { $0.accessoryID == target || $0.pos_variantRowKey == target }) else { return }
                if reduceMotion {
                    proxy.scrollTo(matchedMember.pos_variantRowKey, anchor: .center)
                } else {
                    withAnimation(.easeOut(duration: 0.22)) {
                        proxy.scrollTo(matchedMember.pos_variantRowKey, anchor: .center)
                    }
                }
            }
        }
    }

    private var sheetHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(variantPicker.navigationTitle)
                .font(PPBrandFont.bold(size: 22, relativeTo: .title3))
                .foregroundStyle(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AdminSurface.primaryText)
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.control, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(POSVariantPressStyle())
            .accessibilityLabel(Language.get("Common_Close", alter: nil))
            .accessibilityIdentifier("admin.pos.variants.close")
        }
        .frame(maxWidth: UIDevice.current.userInterfaceIdiom == .pad ? 900 : 640)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private func productOverview(_ primary: PetAccessory, comparing: Bool = false) -> some View {
        let layout = comparing || dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
        return layout {
            POSCatalogThumbnail(accessory: primary, contentMode: .fit)
                .frame(width: comparing ? 160 : 64, height: comparing ? 160 : 68)
                .frame(maxWidth: comparing ? .infinity : nil)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(AdminSurface.hairline, lineWidth: 0.75)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(primary.name)
                    .font(PPBrandFont.bold(size: 18, relativeTo: .headline))
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Text(String(format: Language.get("POS_VariantPicker_OptionsSummaryFormat", alter: nil), variantPicker.members.count))
                    .font(PPBrandFont.bold(size: 13, relativeTo: .caption))
                    .foregroundStyle(AdminSurface.primaryText)
                let totalStock = variantPicker.members.reduce(0) { $0 + $1.pos_branchStock() }
                Text(String(format: Language.get("POS_VariantPicker_BranchStockFormat", alter: nil), totalStock))
                    .font(PPBrandFont.medium(size: 12, relativeTo: .caption))
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private var optionList: some View {
        let baseUnits = cartBaseUnits
        return LazyVStack(spacing: 0) {
            ForEach(variantPicker.members, id: \.pos_variantRowKey) { member in
                let matched = member.accessoryID == variantPicker.scannedAccessoryID
                POSVariantRow(
                    member: member,
                    inCart: viewModel.quantityInCart(for: member),
                    cartBaseUnits: baseUnits[member.accessoryID, default: 0],
                    salesChannel: viewModel.salesChannel,
                    isScannedMatch: matched,
                    preferredGroupID: matched ? variantPicker.scannedQuantityGroupID : nil,
                    isInteractionDisabled: viewModel.isCheckoutBusy || viewModel.isSaleExplicitlyDenied,
                    currency: currency,
                    onIncrement: { increment(member) },
                    onDecrement: {
                        guard !viewModel.isCheckoutBusy else { return }
                        actionError = nil
                        viewModel.decrementQuantity(for: member)
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                )
                .id(member.pos_variantRowKey)
                if member.pos_variantRowKey != variantPicker.members.last?.pos_variantRowKey {
                    Rectangle()
                        .fill(AdminSurface.hairline)
                        .frame(height: 0.75)
                        .padding(.horizontal, 18)
                        .accessibilityHidden(true)
                }
            }
        }
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(AdminSurface.hairline, lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }

    private func increment(_ member: PetAccessory) {
        guard !viewModel.isCheckoutBusy, !viewModel.isSaleExplicitlyDenied else { return }
        actionError = nil
        if member.pos_isIndividuallyTrackedLivePet {
            onSelectExactAnimal(member)
        } else if member.pos_hasMultipleSellUnits(for: viewModel.salesChannel) {
            let groupID = member.accessoryID == variantPicker.scannedAccessoryID
                ? variantPicker.scannedQuantityGroupID : nil
            onSelectSellUnit(member, groupID)
        } else if viewModel.addToCart(member) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else {
            actionError = viewModel.submitError ?? Language.get("POS_ItemUnavailable", alter: nil)
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "shippingbox")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(AdminSurface.secondaryText)
                .accessibilityHidden(true)
            Text(Language.get("POS_VariantPicker_EmptyTitle", alter: nil))
                .font(PPBrandFont.bold(size: 19, relativeTo: .headline))
                .foregroundStyle(AdminSurface.primaryText)
            Text(Language.get("POS_VariantPicker_EmptyMessage", alter: nil))
                .font(PPBrandFont.regular(size: 15, relativeTo: .body))
                .foregroundStyle(AdminSurface.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 24)
    }
}

// MARK: - POS Option Comparison Row

private struct POSVariantRow: View {
    let member: PetAccessory
    let inCart: Int
    let cartBaseUnits: Int
    var salesChannel: POSSalesChannel = .retail
    var isScannedMatch: Bool = false
    var preferredGroupID: String? = nil
    var isInteractionDisabled: Bool = false
    let currency: (Double) -> String
    let onIncrement: () -> Void
    let onDecrement: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var isCodeExpanded = false

    private var option: POSVariantOptionPresentation {
        POSVariantOptionPresentation(member: member, cartBaseUnits: cartBaseUnits,
                                     salesChannel: salesChannel, preferredGroupID: preferredGroupID)
    }
    private var secondaryInk: Color {
        contrast == .increased ? AdminSurface.primaryText : AdminSurface.secondaryText
    }
    private var matchInk: Color {
        Color(uiColor: .ppSuccess)
    }
    private var needsUnitSelection: Bool {
        member.pos_isIndividuallyTrackedLivePet || option.hasMultipleSellUnits
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            identity
            commerce
            if isCodeExpanded, let sku = productCode {
                Text(sku)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(AdminSurface.primaryText)
                    .environment(\.layoutDirection, .leftToRight)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .transition(.opacity)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(isScannedMatch ? matchInk.opacity(0.045) : Color.clear)
        .overlay(alignment: .leading) {
            if isScannedMatch {
                Capsule()
                    .fill(matchInk)
                    .frame(width: 3)
                    .padding(.vertical, 20)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: inCart)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isCodeExpanded)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("admin.pos.variant.\(member.accessoryID)")
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 7) {
            if isScannedMatch {
                Label(Language.get("POS_Variant_MatchedBarcode", alter: nil), systemImage: "barcode.viewfinder")
                    .font(PPBrandFont.bold(size: 12, relativeTo: .caption))
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHint(Language.get("POS_VariantPicker_MatchHint", alter: nil))
            } else if member.isDefaultVariant {
                Label(Language.get("Variant_Default_Badge", alter: nil), systemImage: "checkmark.seal")
                    .font(PPBrandFont.medium(size: 12, relativeTo: .caption))
                    .foregroundStyle(secondaryInk)
            }
            let layout = dynamicTypeSize >= .xxxLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
            layout {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    if member.pos_hasRealColor, let color = member.pos_variantColor {
                        Circle()
                            .fill(Color(uiColor: color.uiColor))
                            .frame(width: 20, height: 20)
                            .overlay {
                                Circle().strokeBorder(AdminSurface.primaryText.opacity(color.requiresContrastBorder ? 0.4 : 0.16), lineWidth: 1)
                            }
                            .accessibilityHidden(true)
                    }
                    Text(member.pos_variantDisplayName)
                        .font(PPBrandFont.bold(size: 18, relativeTo: .headline))
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                priceSummary
            }
        }
    }

    private var priceSummary: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(currency(option.price))
                .font(PPBrandFont.bold(size: 18, relativeTo: .title3))
                .foregroundStyle(AdminSurface.primaryText)
                .environment(\.layoutDirection, .leftToRight)
                .fixedSize(horizontal: false, vertical: true)
            if let groupName = option.priceGroupName {
                Text(groupName)
                    .font(PPBrandFont.medium(size: 12, relativeTo: .caption))
                    .foregroundStyle(secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var commerce: some View {
        Group {
            if dynamicTypeSize >= .xxxLarge {
                stackedCommerce
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 12) {
                        stockStatus.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        cartActions.fixedSize(horizontal: true, vertical: false)
                    }
                    stackedCommerce
                }
            }
        }
    }

    private var stackedCommerce: some View {
        VStack(alignment: .leading, spacing: 12) {
            stockStatus
            cartActions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stockStatus: some View {
        HStack(alignment: .center, spacing: 6) {
            Label(option.isAvailable ? option.stockText : option.unavailableHint,
                  systemImage: option.isAvailable ? "checkmark.circle" : "minus.circle")
                .font(PPBrandFont.medium(size: 13, relativeTo: .caption))
                .foregroundStyle(option.isAvailable ? secondaryInk : AdminSurface.danger)
                .fixedSize(horizontal: false, vertical: true)
            if productCode != nil {
                codeButton
            }
        }
    }

    private var cartActions: some View {
        Group {
            if inCart > 0 && !member.pos_isIndividuallyTrackedLivePet {
                quantityControl
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    incrementButton(compact: false)
                    if inCart > 0 {
                        cartCount
                    }
                }
            }
        }
    }

    private var quantityControl: some View {
        VStack(alignment: .center, spacing: 5) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    decrementButton
                    quantityText
                    incrementButton(compact: true)
                }
                .background(AdminSurface.control, in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 8) {
                    quantityText
                    HStack(spacing: 12) {
                        decrementButton
                        incrementButton(compact: true)
                    }
                    .background(AdminSurface.control, in: Capsule())
                }
            }
            cartCount
        }
    }

    private var quantityText: some View {
        Text(inCart.formatted(.number))
            .font(PPBrandFont.bold(size: 18, relativeTo: .body))
            .foregroundStyle(AdminSurface.primaryText)
            .monospacedDigit()
            .frame(minWidth: 32)
            .contentTransition(reduceMotion ? .identity : .numericText())
            .accessibilityHidden(true)
    }

    private var decrementButton: some View {
        Button(action: onDecrement) {
            Image(systemName: inCart == 1 ? "trash" : "minus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(inCart == 1 ? AdminSurface.danger : AdminSurface.primaryText)
                .frame(width: 44, height: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(POSVariantPressStyle())
        .disabled(isInteractionDisabled)
        .accessibilityLabel(String(format: Language.get(inCart == 1 ? "POS_VariantPicker_RemoveFormat" : "POS_VariantPicker_DecreaseFormat", alter: nil), member.pos_variantDisplayName))
    }

    private var cartCount: some View {
        Text(String(format: Language.get("POS_VariantPicker_InCartFormat", alter: nil), inCart))
            .font(PPBrandFont.medium(size: 12, relativeTo: .caption))
            .foregroundStyle(secondaryInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func incrementButton(compact: Bool) -> some View {
        let title = member.pos_isIndividuallyTrackedLivePet
            ? Language.get("POS_VariantPicker_SelectAnimal", alter: nil)
            : Language.get(option.hasMultipleSellUnits ? "POS_VariantPicker_ChooseUnit" : "POS_Add", alter: nil)
        // Existing tracked selections remain editable even after all stock is
        // in the cart; the exact picker validates every available animal.
        let canIncrement = !isInteractionDisabled && (option.isAvailable || (member.pos_isIndividuallyTrackedLivePet && inCart > 0))
        return Button(action: onIncrement) {
            HStack(spacing: 7) {
                Image(systemName: needsUnitSelection ? (layoutDirection == .rightToLeft ? "chevron.left" : "chevron.right") : "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
                if !compact {
                    Text(title)
                        .font(PPBrandFont.bold(size: 15, relativeTo: .subheadline))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .foregroundStyle(canIncrement ? Color.white : secondaryInk)
            .padding(.horizontal, compact ? 0 : 18)
            .frame(minWidth: compact ? 44 : 100, minHeight: 46)
            .background(canIncrement ? AdminSurface.primary : AdminSurface.control, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(POSVariantPressStyle())
        .disabled(!canIncrement)
        .accessibilityLabel(member.pos_isIndividuallyTrackedLivePet && inCart > 0
            ? String(format: Language.get("POS_VariantPicker_EditSelectionFormat", alter: nil), member.pos_variantDisplayName)
            : compact && !needsUnitSelection
                ? String(format: Language.get("POS_VariantPicker_IncreaseFormat", alter: nil), member.pos_variantDisplayName)
                : "\(title), \(member.pos_variantDisplayName)")
        .accessibilityValue(option.stockText)
        .accessibilityHint(canIncrement || option.isAvailable ? "" : option.unavailableHint)
        .accessibilityIdentifier("admin.pos.variant.add.\(member.accessoryID)")
    }

    private var productCode: String? {
        guard let sku = member.sku?.trimmingCharacters(in: .whitespacesAndNewlines), !sku.isEmpty else { return nil }
        return sku
    }

    private var codeButton: some View {
        Button {
            isCodeExpanded.toggle()
        } label: {
            Image(systemName: isCodeExpanded ? "barcode.viewfinder" : "barcode")
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(isCodeExpanded ? AdminSurface.primaryText : secondaryInk)
                .frame(width: 44, height: 44)
                .background(isCodeExpanded ? AdminSurface.control : Color.clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(POSVariantPressStyle())
        .accessibilityLabel(Language.get(isCodeExpanded ? "POS_VariantPicker_HideCode" : "POS_VariantPicker_ShowCode", alter: nil))
        .accessibilityIdentifier("admin.pos.variant.code.\(member.accessoryID)")
    }
}

private struct POSVariantPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

// MARK: - POS Apex Animal Registry Sheet Component

private struct POSApexAnimalRegistrySheet: View {
    @ObservedObject var unitPicker: POSUnitPickerState
    @Binding var searchQuery: String
    let currency: (Double) -> String
    let onConfirm: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isSearchFocused: Bool = false

    private var rosePrimary: Color { Color(red: 0.88, green: 0.12, blue: 0.32) }
    private var crimsonAccent: Color { Color(red: 0.98, green: 0.28, blue: 0.45) }
    private var emeraldReady: Color { Color(red: 0.06, green: 0.72, blue: 0.51) }

    private var filteredUnits: [POSAnimalUnit] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty { return unitPicker.units }
        return unitPicker.units.filter { unit in
            unit.label.lowercased().contains(query) || unit.unitID.lowercased().contains(query)
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // 1. Top Command Navigation Bar
                commandNavBar

                // 2. Specimen Hero Capsule & Fast Search
                specimenHeroCapsule

                // 3. Specimen Matrix Content
                if unitPicker.isLoading {
                    loadingMatrixView
                } else if unitPicker.units.isEmpty {
                    emptyMatrixView
                } else if filteredUnits.isEmpty {
                    emptySearchResultsView
                } else {
                    specimenCardsList
                }
            }

            // 4. Apex Specimen Dispatch Dock
            apexSpecimenDispatchDock
                .ignoresSafeArea(.container, edges: .bottom)
        }
        .coordinateSpace(name: "AnimalRegistrySpace")
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    // MARK: - Command Navigation Bar

    private var commandNavBar: some View {
        HStack(spacing: 12) {
            // Dismiss Button Pill
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onClose()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                    Text(Language.get("Cancel", alter: "إلغاء"))
                        .font(AdminType.captionBold)
                }
                .foregroundColor(AdminSurface.secondaryText)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.05))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.15 : 0.0), lineWidth: 0.5)
                )
            }
            .buttonStyle(.plain)

            Spacer()

            // Center Modal Title with Pulse Radar
            HStack(spacing: 7) {
                Circle()
                    .fill(rosePrimary)
                    .frame(width: 7, height: 7)
                    .shadow(color: rosePrimary.opacity(0.6), radius: 4, x: 0, y: 0)

                Text(Language.get("POS_ExactAnimalTitle", alter: "اختيار الحيوانات المحددة"))
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.primaryText)
            }

            Spacer()

            // Quick Batch Toggle Pill
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                    unitPicker.toggleSelectAll()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: unitPicker.allSelectableSelected ? "checkmark.circle.fill" : "checklist")
                        .font(.system(size: 13, weight: .bold))
                    Text(unitPicker.allSelectableSelected
                         ? Language.get("POS_DeselectAll", alter: "إلغاء الكل")
                         : Language.get("POS_SelectAll", alter: "تحديد الكل"))
                        .font(AdminType.captionBold)
                }
                .foregroundColor(unitPicker.allSelectableSelected ? rosePrimary : AdminSurface.primaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(unitPicker.allSelectableSelected
                              ? rosePrimary.opacity(0.12)
                              : (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.04)))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(unitPicker.allSelectableSelected ? rosePrimary.opacity(0.4) : Color.clear, lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)
            .disabled(unitPicker.units.isEmpty || unitPicker.isLoading)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    // MARK: - Specimen Hero Capsule & Fast Filter

    private var heroImageURL: URL? {
        guard let product = unitPicker.product else { return nil }
        if let url = PetAccessory.firstImageURL(for: product) {
            return url
        }
        for candidate in product.pos_safeImageURLs {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let url = URL(string: trimmed) {
                return url
            }
        }
        return nil
    }

    private var specimenHeroCapsule: some View {
        VStack(spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                // Glowing Category Glyphic Avatar or Live Pet Photo
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [rosePrimary.opacity(0.20), crimsonAccent.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 48, height: 48)

                    if let heroImageURL {
                        AdminRemoteImage(
                            url: heroImageURL,
                            contentMode: .fill,
                            targetSize: CGSize(width: 96, height: 96)
                        ) {
                            Image(systemName: "pawprint.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(rosePrimary)
                                .shadow(color: rosePrimary.opacity(0.5), radius: 6, x: 0, y: 2)
                        }
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    } else {
                        Image(systemName: "pawprint.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(rosePrimary)
                            .shadow(color: rosePrimary.opacity(0.5), radius: 6, x: 0, y: 2)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(rosePrimary.opacity(0.40), lineWidth: 1.0)
                )

                // Specimen Title & Telemetry Chips
                VStack(alignment: .leading, spacing: 4) {
                    Text(unitPicker.product?.name ?? Language.get("LiveAnimal", alter: "حيوان حي"))
                        .font(AdminType.title3)
                        .foregroundColor(AdminSurface.primaryText)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        // Individual Tracking Pill
                        HStack(spacing: 4) {
                            Circle()
                                .fill(rosePrimary)
                                .frame(width: 5, height: 5)
                            Text(Language.get("POS_ExactAnimalIndividualTracking", alter: "تتبع فردي بالحلقة"))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(rosePrimary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(rosePrimary.opacity(0.12), in: Capsule())

                        // Availability Pill
                        HStack(spacing: 4) {
                            Text("\(unitPicker.units.count)")
                                .font(AdminType.caption2Bold)
                            Text(Language.get("Available", alter: "متوفر"))
                                .font(AdminType.caption2)
                        }
                        .foregroundColor(emeraldReady)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(emeraldReady.opacity(0.12), in: Capsule())
                    }
                }

                Spacer()
            }

            // Inline Ring Tag Search Bar
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(AdminSurface.secondaryText)

                TextField(
                    Language.get("POS_SearchRingPlaceholder", alter: "ابحث برقم الحلقة أو المعرّف (مثال: 220)..."),
                    text: $searchQuery
                )
                .font(AdminType.caption1)
                .foregroundColor(AdminSurface.primaryText)
                .autocapitalization(.none)
                .disableAutocorrection(true)

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    .accessibilityLabel(Language.get("POS_A11y_ClearSearchField", alter: "مسح البحث"))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.6 : 0.3), lineWidth: 0.75)
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(AdminSurface.surface)
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.05), radius: 10, x: 0, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.7 : 0.4), lineWidth: 0.75)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var specimenRows: some View {
        ForEach(filteredUnits, id: \.unitID) { unit in
            ApexAnimalSpecimenCard(
                unit: unit,
                isSelected: unitPicker.selectedUnitIDs.contains(unit.unitID),
                productImageURL: heroImageURL,
                currency: currency,
                rosePrimary: rosePrimary,
                emeraldReady: emeraldReady,
                onToggle: {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                        unitPicker.toggle(unit.unitID)
                    }
                }
            )
        }
    }

    // MARK: - Specimen Cards List

    private var specimenCardsList: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if let message = unitPicker.errorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text(message)
                            .font(AdminType.caption1)
                            .foregroundColor(.orange)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if UIDevice.current.userInterfaceIdiom == .pad && dynamicTypeSize < .xxLarge {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 336), spacing: 12)], spacing: 12) {
                        specimenRows
                    }
                } else {
                    specimenRows
                }

                if unitPicker.hasMore {
                    Button {
                        unitPicker.loadMore()
                    } label: {
                        HStack(spacing: 7) {
                            if unitPicker.isLoadingMore {
                                ProgressView()
                                    .tint(rosePrimary)
                            }
                            Text(Language.get("POS_ExactAnimalLoadMore", alter: "تحميل المزيد من الحيوانات"))
                                .font(AdminType.captionBold)
                                .foregroundColor(rosePrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(rosePrimary.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(rosePrimary.opacity(0.25), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(unitPicker.isLoadingMore)
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 170) // room for floating apex dispatch dock
        }
    }

    // MARK: - Loading & Empty States

    private var loadingMatrixView: some View {
        VStack(spacing: 14) {
            ProgressView()
                .scaleEffect(1.2)
                .tint(rosePrimary)

            Text(Language.get("Loading", alter: "جارٍ التحقق من سجلات الحلقات والوسوم..."))
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyMatrixView: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.orange.opacity(0.12))
                    .frame(width: 64, height: 64)

                Image(systemName: "pawprint.circle.fill")
                    .font(.system(size: 32))
                    .foregroundColor(.orange)
            }

            Text(unitPicker.errorMessage ?? Language.get("POS_ExactUnitEmpty", alter: "لا توجد سجلات حيوانات متاحة حالياً"))
                .font(AdminType.headline)
                .foregroundColor(AdminSurface.primaryText)
                .multilineTextAlignment(.center)

            Text(Language.get("POS_ExactUnitEmptyHint", alter: "تأكد من تسجيل حلقات الحيوانات في المخزون وتحديد أسعار البيع."))
                .font(AdminType.caption1)
                .foregroundColor(AdminSurface.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
    }

    private var emptySearchResultsView: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 30, weight: .light))
                .foregroundColor(AdminSurface.secondaryText.opacity(0.6))

            Text(Language.get("POS_NoMatchingRingTag", alter: "لا توجد حلقة تطابق بحثك"))
                .font(AdminType.subheadline)
                .foregroundColor(AdminSurface.primaryText)

            Button {
                searchQuery = ""
            } label: {
                Text(Language.get("ClearFilter", alter: "مسح البحث"))
                    .font(AdminType.captionBold)
                    .foregroundColor(rosePrimary)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Apex Specimen Dispatch Dock

    private var apexSpecimenDispatchDock: some View {
        VStack(spacing: 0) {
            // Glass Capsule Command Strip
            VStack(spacing: 8) {
                // Live Telemetry Row
                HStack(alignment: .center) {
                    // Selected Count Pill
                    HStack(spacing: 5) {
                        Circle()
                            .fill(unitPicker.selectedUnitIDs.isEmpty ? Color.gray : rosePrimary)
                            .frame(width: 6, height: 6)

                        Text("\(Language.get("POS_ExactAnimalSelectedCount", alter: "الحيوانات المختارة")): \(unitPicker.selectedUnitIDs.count)")
                            .font(AdminType.captionBold)
                            .foregroundColor(AdminSurface.primaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                    )

                    Spacer()

                    // Dynamic Subtotal Live Calculation
                    if unitPicker.selectedSubtotal > 0 {
                        HStack(spacing: 4) {
                            Text(Language.get("Subtotal", alter: "المجموع:"))
                                .font(AdminType.caption2)
                                .foregroundColor(AdminSurface.secondaryText)

                            Text(currency(unitPicker.selectedSubtotal))
                                .font(AdminType.calloutBold)
                                .foregroundColor(rosePrimary)
                        }
                        .transition(.scale.combined(with: .opacity))
                    } else {
                        Text("\(Language.get("POS_ExactAnimalAvailableCount", alter: "المتاح")): \(unitPicker.units.count)")
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }

                // The Kinetic Injection Button
                Button {
                    onConfirm()
                } label: {
                    ZStack {
                        // Background Gradient
                        if !unitPicker.selectedUnitIDs.isEmpty {
                            LinearGradient(
                                colors: [rosePrimary, crimsonAccent],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        } else {
                            LinearGradient(
                                colors: [Color.gray.opacity(0.25), Color.gray.opacity(0.20)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        }

                        // Content
                        HStack(spacing: 9) {
                            Image(systemName: unitPicker.selectedUnitIDs.isEmpty ? "circle.dashed" : "plus.circle.fill")
                                .font(.system(size: 16, weight: .bold))

                            if unitPicker.selectedUnitIDs.isEmpty {
                                Text(Language.get("POS_SelectAtLeastOneAnimal", alter: "اختر حيواناً واحداً على الأقل"))
                                    .font(AdminType.headline)
                            } else {
                                Text("\(Language.get("POS_ExactAnimalConfirm", alter: "إضافة إلى السلة")) • \(currency(unitPicker.selectedSubtotal))")
                                    .font(AdminType.headline)
                            }
                        }
                        .foregroundColor(unitPicker.selectedUnitIDs.isEmpty ? AdminSurface.secondaryText : .white)
                        .padding(.horizontal, 16)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(
                        color: unitPicker.selectedUnitIDs.isEmpty ? Color.clear : rosePrimary.opacity(0.40),
                        radius: 12,
                        x: 0,
                        y: 5
                    )
                }
                .buttonStyle(.plain)
                .disabled(unitPicker.selectedUnitIDs.isEmpty || unitPicker.isLoading)
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 10)
        }
        .background(
            ZStack {
                AdminSurface.surface
                RadialGradient(
                    colors: [
                        rosePrimary.opacity(colorScheme == .dark ? 0.12 : 0.05),
                        .clear
                    ],
                    center: .top,
                    startRadius: 0,
                    endRadius: 200
                )
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.40 : 0.10), radius: 20, x: 0, y: -6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.8 : 0.5), lineWidth: 0.75)
        )
        .padding(.horizontal, 10)
        .padding(.bottom, 16)
    }
}

// MARK: - Apex Animal Specimen Card Component

private struct ApexAnimalSpecimenCard: View {
    let unit: POSAnimalUnit
    let isSelected: Bool
    var productImageURL: URL? = nil
    let currency: (Double) -> String
    let rosePrimary: Color
    let emeraldReady: Color
    let onToggle: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    private var crimsonAccent: Color { Color(red: 0.98, green: 0.28, blue: 0.45) }

    private var resolvedImageURL: URL? {
        let direct = unit.imageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !direct.isEmpty, let url = URL(string: direct) {
            return url
        }
        for candidate in unit.mediaURLs {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let url = URL(string: trimmed) {
                return url
            }
        }
        return productImageURL
    }

    private var formattedShortID: String {
        if unit.unitID.count > 8 {
            return "ID: ••• " + String(unit.unitID.suffix(7))
        }
        return "ID: " + unit.unitID
    }

    var body: some View {
        Button {
            guard unit.isSelectable else { return }
            onToggle()
        } label: {
            HStack(spacing: 12) {
                // 1. Tactile Multi-layer Ring Orb Selector
                ZStack {
                    Circle()
                        .strokeBorder(
                            isSelected ? rosePrimary : Color.gray.opacity(colorScheme == .dark ? 0.4 : 0.3),
                            lineWidth: isSelected ? 2.0 : 1.5
                        )
                        .frame(width: 24, height: 24)

                    if isSelected {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [rosePrimary, Color(red: 0.98, green: 0.35, blue: 0.50)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 16, height: 16)

                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .black))
                            .foregroundColor(.white)
                    }
                }
                .animation(.spring(response: 0.22, dampingFraction: 0.75), value: isSelected)

                // 2. Live Pet Photo Thumbnail
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [rosePrimary.opacity(0.12), crimsonAccent.opacity(0.05)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 44, height: 44)

                    if let imageURL = resolvedImageURL {
                        AdminRemoteImage(
                            url: imageURL,
                            contentMode: .fill,
                            targetSize: CGSize(width: 88, height: 88)
                        ) {
                            Image(systemName: "pawprint.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(rosePrimary.opacity(0.8))
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        Image(systemName: "pawprint.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(rosePrimary.opacity(0.8))
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isSelected
                                ? rosePrimary.opacity(0.55)
                                : Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.6 : 0.3),
                            lineWidth: isSelected ? 1.0 : 0.5
                        )
                )

                // 3. Specimen Holographic Tag & Serial Matrix
                VStack(alignment: .leading, spacing: 4) {
                    // Titanium Ring Tag Badge
                    HStack(spacing: 6) {
                        Image(systemName: "tag.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(isSelected ? rosePrimary : AdminSurface.secondaryText)

                        Text(unit.label)
                            .font(AdminType.calloutBold)
                            .foregroundColor(AdminSurface.primaryText)
                            .environment(\.layoutDirection, .leftToRight)
                    }

                    // SubSubKind & SubSubKindItem Badges
                    if !unit.subSubKindName.isEmpty || !unit.subSubKindItemName.isEmpty {
                        HStack(spacing: 4) {
                            if !unit.subSubKindName.isEmpty {
                                Text(unit.subSubKindName)
                                    .font(AdminType.caption2Bold)
                                    .foregroundColor(rosePrimary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(rosePrimary.opacity(0.08), in: Capsule())
                            }
                            if !unit.subSubKindItemName.isEmpty {
                                Text(unit.subSubKindItemName)
                                    .font(AdminType.caption2)
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(AdminSurface.primaryText.opacity(0.05), in: Capsule())
                            }
                        }
                    }

                    // Serial Registry Chip & Readiness
                    HStack(spacing: 6) {
                        Text(formattedShortID)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(AdminSurface.secondaryText)
                            .environment(\.layoutDirection, .leftToRight)

                        Text("•")
                            .font(.system(size: 10))
                            .foregroundColor(AdminSurface.secondaryText.opacity(0.5))

                        if unit.isSelectable {
                            HStack(spacing: 3) {
                                Circle()
                                    .fill(emeraldReady)
                                    .frame(width: 4, height: 4)
                                Text(Language.get("ReadyToSell", alter: "جاهز للبيع"))
                                    .font(AdminType.caption2)
                                    .foregroundColor(emeraldReady)
                            }
                        } else if unit.sellingPrice <= 0 {
                            Text(Language.get("POS_ExactAnimalPriceRequired", alter: "يحتاج تسعير"))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(.orange)
                        } else {
                            Text(Language.get("AtAnotherBranch", alter: "في فرع آخر"))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Spacer()

                // 3. Selling Price Monospaced Badge
                VStack(alignment: .trailing, spacing: 2) {
                    if unit.isSelectable {
                        Text(currency(unit.sellingPrice))
                            .font(AdminType.calloutBold)
                            .foregroundColor(isSelected ? rosePrimary : AdminSurface.primaryText)

                        Text(Language.get("POS_UnitDirectPrice", alter: "سعر السجل"))
                            .font(.system(size: 10, weight: .regular))
                            .foregroundColor(AdminSurface.secondaryText)
                    } else if unit.sellingPrice > 0 {
                        Text(currency(unit.sellingPrice))
                            .font(AdminType.calloutBold)
                            .foregroundColor(AdminSurface.secondaryText)

                        Text(Language.get("POS_UnitDirectPrice", alter: "سعر السجل"))
                            .font(.system(size: 10, weight: .regular))
                            .foregroundColor(AdminSurface.secondaryText.opacity(0.7))
                    } else {
                        Text("—")
                            .font(AdminType.headline)
                            .foregroundColor(.orange)
                    }
                }
            }
            .opacity(unit.isSelectable ? 1.0 : 0.55)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(
                ZStack {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(rosePrimary.opacity(colorScheme == .dark ? 0.12 : 0.06))

                        LinearGradient(
                            colors: [rosePrimary.opacity(0.08), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(AdminSurface.surface)
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? rosePrimary.opacity(0.65)
                            : Color(uiColor: .ppSurfaceBorder).opacity(colorScheme == .dark ? 0.7 : 0.35),
                        lineWidth: isSelected ? 1.5 : 0.75
                    )
            )
            .shadow(
                color: isSelected ? rosePrimary.opacity(0.18) : Color.black.opacity(colorScheme == .dark ? 0.20 : 0.03),
                radius: isSelected ? 8 : 4,
                x: 0,
                y: isSelected ? 3 : 1
            )
            .scaleEffect(isSelected ? 1.01 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(!unit.isSelectable)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Cart Anchor Preference

private struct POSCartAnchorKey: PreferenceKey {
    static var defaultValue: CGRect { .zero }
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

// MARK: - Catalog Thumbnail

private struct POSCatalogThumbnail: View {
    let accessory: PetAccessory
    var contentMode: ContentMode = .fill

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            ZStack {
                AdminSurface.control
                if let url = resolvedImageURL {
                    AdminRemoteImage(
                        url: url,
                        contentMode: contentMode,
                        targetSize: UIDevice.current.userInterfaceIdiom == .pad ? CGSize(width: 180, height: 160) : CGSize(width: 140, height: 120)
                    ) {
                        glyph
                    }
                    .frame(width: w, height: h)
                    .clipped()
                } else {
                    glyph
                }
            }
            .frame(width: w, height: h)
            .clipped()
        }
        .allowsHitTesting(false)
    }

    private var resolvedImageURL: URL? {
        if let url = PetAccessory.firstImageURL(for: accessory) {
            return url
        }
        for candidate in accessory.pos_safeImageURLs {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let url = URL(string: trimmed) {
                return url
            }
        }
        return nil
    }

    private var glyph: some View {
        Image(systemName: accessory.isLivePet ? "pawprint" : "photo")
            .font(.system(size: 18, weight: .medium))
            .foregroundColor(AdminSurface.secondaryText.opacity(0.55))
    }
}

// MARK: - Catalog Tile

/// Reports its own live frame so the fly-to-cart ghost can start exactly here.
private struct POSCatalogTile: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let item: POSCatalogDisplayItem
    let quantities: (count: Int, baseUnits: Int)
    let salesChannel: POSSalesChannel
    let currency: (Double) -> String
    let onTap: (CGRect) -> Void

    init(
        item: POSCatalogDisplayItem,
        quantities: (count: Int, baseUnits: Int),
        salesChannel: POSSalesChannel,
        currency: @escaping (Double) -> String,
        onTap: @escaping (CGRect) -> Void
    ) {
        self.item = item
        self.quantities = quantities
        self.salesChannel = salesChannel
        self.currency = currency
        self.onTap = onTap
    }

    private var inCart: Int { quantities.count }
    private var accessory: PetAccessory { item.primaryAccessory }
    private var isWholesaleMode: Bool { salesChannel == .wholesale }
    private var isSellableInChannel: Bool {
        if isWholesaleMode {
            return item.members.contains { $0.pos_supportsWholesale }
        }
        return item.isSellable
    }

    private var priceDisplayString: String {
        switch item {
        case .single(let acc):
            let p = isWholesaleMode ? acc.pos_wholesalePrice() : acc.pos_canonicalUnitPrice
            return currency(p)
        case .family(_, let members, let primary):
            let sellable = members.filter { $0.pos_isSellable }
            let targetMembers = sellable.isEmpty ? members : sellable
            let prices = targetMembers.map { isWholesaleMode ? $0.pos_wholesalePrice() : $0.pos_canonicalUnitPrice }
            guard let minP = prices.min(), let maxP = prices.max() else {
                let defaultPrice = isWholesaleMode ? primary.pos_wholesalePrice() : primary.pos_canonicalUnitPrice
                return currency(defaultPrice)
            }
            if abs(minP - maxP) < 0.01 {
                return currency(minP)
            }
            return "\(currency(minP)) - \(currency(maxP))"
        }
    }

    @ScaledMetric(relativeTo: .body) private var textBudget: CGFloat = 78
    private var tileHeight: CGFloat {
        let media: CGFloat = dynamicTypeSize.isAccessibilitySize ? 112 : 96
        return media + max(78, textBudget) * (dynamicTypeSize.isAccessibilitySize ? 1.45 : 1)
    }

    @MainActor
    private var totalStock: Int {
        item.totalBranchStock
    }

    @MainActor
    private var remainingStock: Int {
        max(0, totalStock - quantities.baseUnits)
    }

    @MainActor
    private var stockText: String {
        if remainingStock <= 0 {
            return Language.get("POS_OutOfStock", alter: "نفد المخزون")
        }
        return String(
            format: Language.get("POS_RemainingStockFormat", alter: "المتبقي: %d"),
            remainingStock
        )
    }

    @MainActor
    private var stockDotColor: Color {
        if remainingStock <= 0 { return .red }
        if remainingStock <= 3 { return .orange }
        return Color(red: 0.1, green: 0.72, blue: 0.45)
    }

    @MainActor
    private var stockTextColor: Color {
        if remainingStock <= 0 { return .red }
        if remainingStock <= 3 { return AdminSurface.primaryText }
        return AdminSurface.secondaryText
    }

    var body: some View {
        GeometryReader { geo in
            Button {
                onTap(geo.frame(in: .named(POSFastSellSpace.root)))
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    // Give one-line names extra image space without cropping packaging.
                    ZStack(alignment: .topTrailing) {
                        POSCatalogThumbnail(accessory: accessory, contentMode: accessory.isLivePet ? .fill : .fit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        if inCart > 0 {
                            Text("\(inCart)")
                                .font(AdminType.captionBold)
                                .monospacedDigit()
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 22, minHeight: 22)
                                .background(AdminSurface.primary, in: Capsule())
                                .overlay(Capsule().strokeBorder(AdminSurface.surface, lineWidth: 1))
                                .padding(3)
                        }

                        // Top-leading variant indicator
                        VStack {
                            HStack {
                                if item.isFamily {
                                    if item.dimension == .color && !item.variantColors.isEmpty {
                                        HStack(spacing: 3) {
                                            ForEach(item.variantColors.prefix(3), id: \.identifier) { color in
                                                Circle()
                                                    .fill(Color(uiColor: color.uiColor))
                                                    .frame(width: 7, height: 7)
                                                    .overlay(
                                                        Circle().stroke(Color.white.opacity(0.8), lineWidth: 0.75)
                                                    )
                                            }
                                            Text("\(item.members.count)")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundColor(.white)
                                        }
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2.5)
                                        .background(Color.black.opacity(0.65), in: Capsule())
                                        .padding(4)
                                    } else {
                                        HStack(spacing: 3.5) {
                                            Image(systemName: item.dimensionIconName)
                                                .font(.system(size: 8, weight: .bold))
                                                .foregroundColor(.white)
                                            Text("\(item.members.count)")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundColor(.white)
                                        }
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2.5)
                                        .background(Color.black.opacity(0.65), in: Capsule())
                                        .padding(4)
                                    }
                                } else if accessory.pos_hasRealColor, let color = accessory.pos_variantColor {
                                    Circle()
                                        .fill(Color(uiColor: color.uiColor))
                                        .frame(width: 10, height: 10)
                                        .overlay(
                                            Circle().stroke(color.requiresContrastBorder ? Color.gray.opacity(0.3) : Color.white, lineWidth: 1)
                                        )
                                        .shadow(color: Color.black.opacity(0.2), radius: 2, x: 0, y: 1)
                                        .padding(4)
                                } else if !accessory.pos_variantShortBadge.isEmpty {
                                    Text(accessory.pos_variantShortBadge)
                                        .font(.system(size: 8, weight: .bold, design: .rounded))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 2)
                                        .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        .padding(4)
                                } else if accessory.pos_hasMultipleSellUnits(for: salesChannel) {
                                    HStack(spacing: 2.5) {
                                        Image(systemName: "square.2.layers.3d.top.filled")
                                            .font(.system(size: 8, weight: .bold))
                                        Text(Language.get("POS_MultipleUnits_Badge", alter: "وحدات"))
                                            .font(Font.custom("Beiruti-Bold", size: 10))
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(AdminSurface.primary.opacity(0.85), in: Capsule())
                                    .padding(4)
                                }
                                Spacer()
                            }
                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Bottom: All labels anchored to bottom, laid out from bottom to top with guaranteed priority
                    VStack(alignment: .leading, spacing: 1.5) {
                        HStack(spacing: 2) {
                            Text(accessory.name)
                                .font(PPBrandFont.medium(Language.isRTL() ? 15 : 13, relativeTo: .subheadline))
                                .foregroundColor(AdminSurface.primaryText)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 0)
                        }

                        HStack(spacing: 2) {
                            if isWholesaleMode && !accessory.pos_supportsWholesale && !item.isFamily {
                                Text(Language.get("POS_Wholesale_Unavailable_Badge", alter: "غير متاح للجملة"))
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(Color.gray)
                                    .lineLimit(1)
                            } else {
                                Text(priceDisplayString)
                                    .font(PPBrandFont.bold(Language.isRTL() ? 16 : 15, relativeTo: .callout))
                                    .foregroundColor(isWholesaleMode ? Color(uiColor: .systemTeal) : AdminSurface.primaryText)
                                    .lineLimit(2)
                                    .monospacedDigit()
                            }

                            Spacer(minLength: 0)

                            if accessory.pos_isIndividuallyTrackedLivePet {
                                Image(systemName: "pawprint.fill")
                                    .font(.system(size: 8))
                                    .foregroundColor(AdminSurface.secondaryText)
                            }
                        }

                        HStack(spacing: 3) {
                            Circle()
                                .fill(stockDotColor)
                                .frame(width: 4, height: 4)

                            Text(stockText)
                                .font(PPBrandFont.medium(12, relativeTo: .caption))
                                .foregroundColor(stockTextColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.9)

                            Spacer(minLength: 0)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                }
                .allowsHitTesting(false)
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(inCart > 0 ? AdminSurface.primarySoft : AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .opacity(isWholesaleMode && !accessory.pos_supportsWholesale && !item.isFamily ? 0.45 : 1.0)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(inCart > 0 ? AdminSurface.primary : AdminSurface.hairline.opacity(0.24), lineWidth: inCart > 0 ? 1.5 : 0.5)
                )
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(POSTilePressStyle())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityLabel("\(accessory.name), \(priceDisplayString), \(stockText)")
            .accessibilityValue(inCart > 0 ? String(format: Language.get("POS_Tile_InCart", alter: nil), inCart) : "")
            .accessibilityAddTraits(inCart > 0 ? .isSelected : [])
            .accessibilityHint(
                item.isFamily
                    ? item.dimension.selectionTitle
                    : (accessory.pos_isIndividuallyTrackedLivePet
                        ? Language.get("POS_ExactAnimalTitle", alter: "اختيار الحيوانات المحددة")
                        : Language.get("POS_AddToCartHint", alter: "إضافة هذا العنصر إلى السلة"))
            )
        }
        .frame(height: tileHeight)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct POSTilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? AdminAnimation.pressScale : 1)
            .animation(AdminAnimation.fast, value: configuration.isPressed)
    }
}

// MARK: - Cart Item Row

private struct CartItemRow: View {
    let item: POSCartItem
    let onIncrease: () -> Void
    let onDecrease: () -> Void
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.xs) {
            HStack(spacing: AdminSpacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.accessory.name)
                            .font(AdminType.calloutBold)
                            .foregroundColor(AdminSurface.primaryText)

                        if item.accessory.pos_hasRealColor, let color = item.accessory.pos_variantColor {
                            HStack(spacing: 3) {
                                Circle()
                                    .fill(Color(uiColor: color.uiColor))
                                    .frame(width: 8, height: 8)
                                    .overlay(
                                        Circle().stroke(color.requiresContrastBorder ? Color.gray.opacity(0.3) : Color.white.opacity(0.3), lineWidth: 0.5)
                                    )
                                Text(color.localizedName)
                                    .font(AdminType.caption2Bold)
                                    .foregroundColor(AdminSurface.secondaryText)
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(AdminSurface.fieldBackground, in: Capsule())
                        } else if (item.accessory.belongsToVariantFamily || item.accessory.isVariant) && !item.accessory.isLivePet && !item.isIndividuallyTracked {
                            HStack(spacing: 3) {
                                if !item.accessory.pos_variantShortBadge.isEmpty {
                                    Text(item.accessory.pos_variantShortBadge)
                                        .font(.system(size: 8, weight: .bold, design: .rounded))
                                        .foregroundColor(AdminSurface.primary)
                                } else {
                                    Image(systemName: item.accessory.pos_variantDimension.sfSymbolName)
                                        .font(.system(size: 8))
                                        .foregroundColor(AdminSurface.secondaryText)
                                }
                                Text(item.accessory.pos_variantDisplayName)
                                    .font(AdminType.caption2Bold)
                                    .foregroundColor(AdminSurface.secondaryText)
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(AdminSurface.fieldBackground, in: Capsule())
                        }
                    }
                    HStack(spacing: 4) {
                        if item.unitsPerGroup > 1 || item.salesChannel == "wholesale" {
                            Text(item.localizedGroupName)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(item.salesChannel == "wholesale" ? Color(uiColor: .systemTeal) : AdminSurface.primary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background((item.salesChannel == "wholesale" ? Color(uiColor: .systemTeal) : AdminSurface.primary).opacity(0.12), in: Capsule())
                        }
                        if let lotNum = item.lotNumber, !lotNum.isEmpty {
                            Text("LOT: \(lotNum)")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(.blue)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.blue.opacity(0.12), in: Capsule())
                        }
                        if item.isExpired {
                            HStack(spacing: 2) {
                                Image(systemName: "exclamationmark.octagon.fill")
                                    .font(.system(size: 9, weight: .bold))
                                Text(Language.get("pos_cart_item_expired", alter: "منتهي الصلاحية"))
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .foregroundColor(.red)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.red.opacity(0.14), in: Capsule())
                        } else if item.isNearExpiry {
                            HStack(spacing: 2) {
                                Image(systemName: "clock.badge.exclamationmark.fill")
                                    .font(.system(size: 9, weight: .bold))
                                Text(Language.get("pos_cart_item_near_expiry", alter: "قريب الانتهاء"))
                                    .font(.system(size: 10, weight: .bold))
                            }
                            .foregroundColor(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                        }
                        if item.unitsPerGroup > 1 {
                            Text(String(format: Language.get("POS_BaseUnitsDeductionFormat", alter: "(%d قطعة)"), item.baseUnitQuantity))
                                .font(AdminType.caption2)
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                        Text(formatCurrency(item.unitPriceDisplay))
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }

                Spacer()

                HStack(spacing: 2) {
                    Button(action: onDecrease) {
                        Image(systemName: "minus")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 28, height: 28)
                    }
                    .foregroundColor(AdminSurface.primary)
                    .background(AdminSurface.control, in: Circle())

                    Text("\(item.quantity)")
                        .font(AdminType.calloutBold)
                        .foregroundColor(AdminSurface.primaryText)
                        .frame(minWidth: 28)

                    Button(action: onIncrease) {
                        Image(systemName: item.isIndividuallyTracked ? "pawprint" : "plus")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 28, height: 28)
                    }
                    .foregroundColor(.white)
                    .background(AdminSurface.primary, in: Circle())
                }

                Text(formatCurrency(item.lineTotal))
                    .font(AdminType.calloutBold)
                    .foregroundColor(AdminSurface.primaryText)
                    .frame(minWidth: 70, alignment: .trailing)

                Button(action: onRemove) {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 14))
                        .foregroundColor(.red)
                        .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                }
            }

            // Exact animals sold on this line, so the operator can audit before checkout.
            if item.isIndividuallyTracked, !item.unitRingTags.isEmpty {
                Text(item.unitRingTags.joined(separator: " · "))
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText)
                    .lineLimit(2)
                    .environment(\.layoutDirection, .leftToRight)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !item.unitSubSubKinds.isEmpty || !item.unitSubSubKindItems.isEmpty {
                HStack(spacing: 6) {
                    if !item.unitSubSubKinds.isEmpty {
                        Text(item.unitSubSubKinds.joined(separator: " · "))
                            .font(AdminType.caption2Bold)
                            .foregroundColor(AdminSurface.primary)
                    }
                    if !item.unitSubSubKindItems.isEmpty {
                        Text("(\(item.unitSubSubKindItems.joined(separator: " · ")))")
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(AdminSpacing.md)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.medium))
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.medium)
                .stroke(item.isExpired ? Color.red.opacity(0.6) : AdminSurface.hairline, lineWidth: item.isExpired ? 1.5 : 1.0)
        )
    }

    private func formatCurrency(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "QAR"
        formatter.locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA")
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f %@", value, Language.get("QAR", alter: "ر.ق"))
    }
}

// MARK: - POS Receipt Cart Row

private struct POSCartCardRow: View {
    let item: POSCartItem
    let currency: (Double) -> String
    var isFrontCard: Bool = true
    var isPadCounter = false
    let onIncrease: () -> Void
    let onDecrease: () -> Void
    let onRemove: () -> Void
    let onOpenUnitPicker: (() -> Void)?
    var onOpenSellUnitPicker: (() -> Void)? = nil
    var onTapQuantity: (() -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var hasMultipleSellUnits: Bool {
        item.accessory.pos_hasMultipleSellUnits(
            for: POSSalesChannel(rawValue: item.salesChannel) ?? .retail
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isPadCounter {
                HStack(alignment: .top, spacing: 10) {
                    productThumbnail
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            identity.frame(maxWidth: .infinity, alignment: .leading)
                            lineAmount.layoutPriority(1)
                        }
                        if !item.isIndividuallyTracked { merchandiseDetails }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                if item.quantity > 1 { unitPrice.fixedSize() }
                                Spacer(minLength: 0)
                                editingControls.fixedSize()
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                if item.quantity > 1 { unitPrice }
                                editingControls.frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        }
                    }
                }
            } else if dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .top, spacing: 10) {
                    productThumbnail
                    identity.frame(maxWidth: .infinity, alignment: .leading)
                }
                if !item.isIndividuallyTracked { merchandiseDetails }
                priceSummary
                editingControls
            } else {
                HStack(alignment: .top, spacing: 10) {
                    productThumbnail
                    VStack(alignment: .leading, spacing: 4) {
                        identity
                        if !item.isIndividuallyTracked { merchandiseDetails }
                        priceAndQuantity
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if item.isIndividuallyTracked {
                livePetRingsShelf
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(item.accessory.name)
    }

    private var productThumbnail: some View {
        POSCatalogThumbnail(accessory: item.accessory, contentMode: .fit)
            .frame(width: 52, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AdminSurface.hairline, lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }

    private var priceAndQuantity: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 6) {
                priceSummary.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                editingControls
            }
            VStack(alignment: .leading, spacing: 2) {
                priceSummary
                editingControls
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var priceSummary: some View {
        VStack(alignment: .leading, spacing: 0) {
            lineAmount
            if item.quantity > 1 { unitPrice }
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.accessory.name)
                .font(AdminType.subheadlineBold)
                .foregroundStyle(AdminSurface.primaryText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            variantIdentity
        }
    }

    /// Use the same complete, localized option description as the receipt.
    /// A color chip alone must not hide another selected dimension.
    private var selectedOptionText: String? {
        if item.accessory.isLivePet || item.isIndividuallyTracked {
            return item.accessory.pos_hasRealColor ? item.accessory.pos_variantColor?.localizedName : nil
        }
        let description = item.accessory.pos_smartVariantDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let desc = description, isValidOptionCandidate(desc) {
            return desc
        }
        let fallback = item.accessory.pos_variantDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if isValidOptionCandidate(fallback) {
            return fallback
        }
        let resolved = item.accessory.resolvedOptionDisplayTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let res = resolved, isValidOptionCandidate(res) {
            return res
        }
        return nil
    }

    private func isValidOptionCandidate(_ value: String) -> Bool {
        guard !value.isEmpty,
              value != item.accessory.name,
              value != item.accessory.nameEn,
              value != item.accessory.accessoryID,
              value != item.accessory.sku,
              !value.lowercased().contains("catalog_"),
              !value.lowercased().hasPrefix("catalog") else { return false }
        return true
    }

    @ViewBuilder
    private var variantIdentity: some View {
        if let optionText = selectedOptionText {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                if item.accessory.pos_hasRealColor, let color = item.accessory.pos_variantColor {
                    Circle()
                        .fill(Color(uiColor: color.uiColor))
                        .frame(width: 9, height: 9)
                        .overlay {
                            Circle().strokeBorder(
                                color.requiresContrastBorder ? AdminSurface.primaryText.opacity(0.4) : .clear,
                                lineWidth: 0.75
                            )
                        }
                        .accessibilityHidden(true)
                }
                Text(optionText)
                    .font(AdminType.captionBold)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }

        if item.isIndividuallyTracked {
            Label(
                Language.get("POS_LiveSpecimen_Tag", alter: "حيوان حي"),
                systemImage: "pawprint.fill"
            )
            .font(AdminType.captionBold)
            .foregroundStyle(AdminSurface.secondaryText)
        }
    }

    private var lineAmount: some View {
        Text(currency(item.lineTotal))
            .font(AdminType.calloutBold)
            .foregroundStyle(AdminSurface.primaryText)
            .monospacedDigit()
            .environment(\.layoutDirection, .leftToRight)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(
                Language.get("POS_Total", alter: "الإجمالي") + " " + currency(item.lineTotal)
            )
    }

    private var unitPrice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(currency(item.unitPriceDisplay))
                .monospacedDigit()
                .environment(\.layoutDirection, .leftToRight)
            Text(Language.get("POS_Each", alter: "للقطعة"))
        }
        .font(AdminType.caption)
        .foregroundStyle(AdminSurface.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var merchandiseDetails: some View {
        if item.unitsPerGroup > 1 || hasMultipleSellUnits {
            if isFrontCard, hasMultipleSellUnits, let onOpenSellUnitPicker {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onOpenSellUnitPicker()
                } label: {
                    sellUnitLabel
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                sellUnitLabel
            }
        }

        if let lotNumber = item.lotNumber, !lotNumber.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(Language.get("POS_Payment_Lot", alter: "التشغيلة"))
                    .font(AdminType.caption)
                Text(verbatim: lotNumber)
                    .font(.system(.caption, design: .monospaced))
                    .environment(\.layoutDirection, .leftToRight)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(AdminSurface.secondaryText)
            .accessibilityElement(children: .combine)
        }

        if item.isExpired {
            Label(
                Language.get("pos_cart_item_expired", alter: "منتهي الصلاحية"),
                systemImage: "exclamationmark.octagon.fill"
            )
            .font(AdminType.captionBold)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
        } else if item.isNearExpiry {
            Label(
                Language.get("pos_cart_item_near_expiry", alter: "قريب الانتهاء"),
                systemImage: "clock.badge.exclamationmark.fill"
            )
            .font(AdminType.captionBold)
            .foregroundStyle(AdminSurface.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sellUnitLabel: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(item.localizedGroupName)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: "× \(item.unitsPerGroup)")
                .monospacedDigit()
                .environment(\.layoutDirection, .leftToRight)
            if isFrontCard && hasMultipleSellUnits && onOpenSellUnitPicker != nil {
                Image(systemName: "chevron.down")
                    .accessibilityHidden(true)
            }
        }
        .font(AdminType.captionBold)
        .foregroundStyle(Color(uiColor: .ppAccentText))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var editingControls: some View {
        if isFrontCard {
            HStack(spacing: 0) {
                HStack(spacing: 0) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onDecrease()
                    } label: {
                        Image(systemName: "minus")
                            .font(.body.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(Language.get("POS_DecreaseQty", alter: "إنقاص الكمية"))

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onTapQuantity?()
                    } label: {
                        Text("\(item.quantity)")
                            .font(AdminType.subheadlineBold)
                            .monospacedDigit()
                            .environment(\.layoutDirection, .leftToRight)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(onTapQuantity == nil)
                    .accessibilityLabel(String(
                        format: Language.get("POS_QuantityValueFormat", alter: "الكمية %d، اضغط للتعديل"),
                        item.quantity
                    ))
                    .accessibilityHint(
                        Language.get("POS_TapToEditQuantity_Hint", alter: "اضغط لتعديل الكمية بواسطة لوحة المفاتيح")
                    )

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onIncrease()
                    } label: {
                        Image(systemName: item.isIndividuallyTracked ? "pawprint.fill" : "plus")
                            .font(.body.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(item.isIndividuallyTracked
                        ? Language.get("POS_SelectUnits", alter: "اختيار الحيوانات")
                        : Language.get("POS_IncreaseQty", alter: "زيادة الكمية"))
                }
                // Quantity arithmetic keeps its familiar minus/count/plus order
                // in both languages; the surrounding receipt remains semantic.
                .environment(\.layoutDirection, .leftToRight)
                .foregroundStyle(AdminSurface.primaryText)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onRemove()
                } label: {
                    Image(systemName: "trash")
                        .font(.body)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Language.get("POS_RemoveItem", alter: "حذف من السلة"))
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
        } else {
            Text(verbatim: "× \(item.quantity)")
                .font(AdminType.captionBold)
                .foregroundStyle(AdminSurface.secondaryText)
                .monospacedDigit()
                .environment(\.layoutDirection, .leftToRight)
        }
    }

    private var livePetRingsShelf: some View {
        let visibleTags = item.unitRingTags.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let effectiveTags = visibleTags.isEmpty
            ? item.unitIDs.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            : visibleTags

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(
                    Language.get("POS_LivePet_Rings_Label", alter: "الحجول:"),
                    systemImage: "circle.circle"
                )
                .font(AdminType.captionBold)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                if isFrontCard, let onOpenUnitPicker {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onOpenUnitPicker()
                    } label: {
                        Label(
                            Language.get("POS_EditRings", alter: "تعديل"),
                            systemImage: "pencil"
                        )
                        .font(AdminType.captionBold)
                        .foregroundStyle(Color(uiColor: .ppAccentText))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(
                        Language.get("POS_TapToChangeRings_Hint", alter: "اضغط لتعديل اختيار الحجول")
                    )
                }
            }

            if effectiveTags.isEmpty {
                Text(Language.get("POS_SelectRingTagsPrompt", alter: "اضغط لاختيار أرقام الحجول"))
                    .font(AdminType.caption)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(effectiveTags.enumerated()), id: \.offset) { _, tag in
                        ringTag(tag)
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(effectiveTags.enumerated()), id: \.offset) { _, tag in
                            ringTag(tag)
                        }
                    }
                }
            }

            if !item.unitSubSubKinds.isEmpty {
                Text(item.unitSubSubKinds.joined(separator: " · "))
                    .font(AdminType.caption)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !item.unitSubSubKindItems.isEmpty {
                Text(item.unitSubSubKindItems.joined(separator: " · "))
                    .font(AdminType.caption)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ringTag(_ tag: String) -> some View {
        Text(verbatim: "#\(tag)")
            .font(.system(.caption, design: .monospaced).weight(.medium))
            .foregroundStyle(AdminSurface.primaryText)
            .environment(\.layoutDirection, .leftToRight)
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
    }
}

// MARK: - POS Receipt Cart List

private struct POSStackedCartDeck: View {
    let items: [POSCartItem]
    let currency: (Double) -> String
    @Binding var isExpanded: Bool
    var isPadCounter = false
    let onIncrease: (POSCartItem) -> Void
    let onDecrease: (POSCartItem) -> Void
    let onRemove: (POSCartItem) -> Void
    let onOpenUnitPicker: (PetAccessory) -> Void
    let onBringToFront: (POSCartItem) -> Void
    var onTapQuantity: ((POSCartItem) -> Void)? = nil
    var onOpenSellUnitPicker: ((POSCartItem) -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var summaryActionTitle: String {
        Language.get("POS_Payment_ShowInSummary", alter: "إظهار في الملخص")
    }

    var body: some View {
        let displayItems = Array(items.reversed())
        Group {
            if isExpanded {
                VStack(spacing: 0) {
                        ForEach(displayItems) { item in
                            row(for: item)
                                .contextMenu {
                                    Button {
                                        showInSummary(item)
                                    } label: {
                                        Label(summaryActionTitle, systemImage: "arrow.up.to.line")
                                    }
                                }
                                .accessibilityAction(named: Text(summaryActionTitle)) {
                                    showInSummary(item)
                                }

                            if item.id != displayItems.last?.id {
                                Divider()
                                    .overlay(AdminSurface.hairline)
                                    .accessibilityHidden(true)
                            }
                        }
                }
            } else if let frontItem = displayItems.first {
                row(for: frontItem)
            }
        }
        .onChange(of: items.count) { count in
            guard count <= 1, isExpanded else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                isExpanded = false
            }
        }
    }

    private func row(for item: POSCartItem) -> some View {
        POSCartCardRow(
            item: item,
            currency: currency,
            isFrontCard: true,
            isPadCounter: isPadCounter,
            onIncrease: {
                if item.isIndividuallyTracked {
                    onOpenUnitPicker(item.accessory)
                } else {
                    onIncrease(item)
                }
            },
            onDecrease: { onDecrease(item) },
            onRemove: { onRemove(item) },
            onOpenUnitPicker: { onOpenUnitPicker(item.accessory) },
            onOpenSellUnitPicker: onOpenSellUnitPicker.map { action in { action(item) } },
            onTapQuantity: onTapQuantity.map { action in { action(item) } }
        )
    }

    private func showInSummary(_ item: POSCartItem) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            onBringToFront(item)
            isExpanded = false
        }
    }
}

// MARK: - POS Discount Sheet

struct POSDiscountSheet: View {
    let subtotal: Double
    let currentDiscount: POSDiscount?
    let currency: (Double) -> String
    let onApply: (POSDiscount) -> Void
    let onRemove: () -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var discountType: POSDiscountType = .percentage
    @State private var percentageValue: Double = 10.0
    @State private var fixedValueText: String = ""
    @State private var selectedPercentPreset: Double? = 10.0
    @State private var selectedFixedPreset: Double? = nil
    @State private var showTactilePad: Bool = false

    private var emeraldColor: Color { Color(red: 0.06, green: 0.72, blue: 0.51) }

    private var percentPresets: [Double] {
        [5, 10, 15, 20, 25, 50]
    }

    private var fixedPresets: [Double] {
        let candidates: [Double] = [5, 10, 15, 20, 25, 50, 100, 200]
        return candidates.filter { $0 < subtotal }
    }

    /// The discount the sheet would apply. Built once here so the previewed
    /// amount and the applied amount can never diverge: both go through
    /// `POSDiscount.calculateAmount`, which is the only discount authority.
    private var draftDiscount: POSDiscount {
        POSDiscount(
            type: discountType,
            value: discountType == .percentage ? percentageValue : POSMoney.parse(fixedValueText)
        )
    }

    private var calculatedDiscountAmount: Double {
        draftDiscount.calculateAmount(subtotal: subtotal)
    }

    private var calculatedNetTotal: Double {
        max(0, POSMoney.round(subtotal - calculatedDiscountAmount))
    }

    private var isValid: Bool {
        calculatedDiscountAmount > 0 && calculatedDiscountAmount <= subtotal
    }

    init(
        subtotal: Double,
        currentDiscount: POSDiscount?,
        currency: @escaping (Double) -> String,
        onApply: @escaping (POSDiscount) -> Void,
        onRemove: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.subtotal = subtotal
        self.currentDiscount = currentDiscount
        self.currency = currency
        self.onApply = onApply
        self.onRemove = onRemove
        self.onDismiss = onDismiss

        if let cur = currentDiscount {
            _discountType = State(initialValue: cur.type)
            if cur.type == .percentage {
                _percentageValue = State(initialValue: cur.value)
                _selectedPercentPreset = State(initialValue: cur.value)
            } else {
                _fixedValueText = State(initialValue: String(format: "%.2f", cur.value))
                _selectedFixedPreset = State(initialValue: cur.value)
            }
        }
    }

    var body: some View {
        NavigationView {
            ZStack {
                AdminSurface.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 12) {
                        // 1. Original Order Subtotal Card
                        originalSubtotalCard

                        // 2. Discount Mode Segmented Selector
                        discountModeSelector

                        // 3. Presets Row
                        presetsSection

                        // 4. Custom Value Input & Steppers
                        customValueSection

                        // 5. Live Telemetry & Calculations Card
                        liveCalculationCard


                    }
                    .padding(AdminSpacing.screenMargin)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actionButtonsSection
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(AdminSurface.surface)
                    .overlay(alignment: .top) { Rectangle().fill(AdminSurface.hairline.opacity(0.35)).frame(height: 1) }
            }
            .navigationTitle(Language.get("POS_Discount_Title", alter: "تطبيق الخصم"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(Language.get("POS_Discount_Title", alter: "تطبيق الخصم"))
                        .font(PPBrandFont.bold(18, relativeTo: .headline))
                        .foregroundStyle(AdminSurface.primaryText)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        onDismiss()
                    } label: {
                        Text(Language.get("Close", alter: "إغلاق"))
                            .font(AdminType.calloutBold)
                            .foregroundColor(AdminSurface.primary)
                    }
                }
            }
            .sheet(isPresented: $showTactilePad) {
                if discountType == .percentage {
                    let config = PPTactileNumberPadConfig(
                        title: Language.get("POS_Discount_Percentage", alter: "نسبة الخصم"),
                        subtitle: String(format: Language.get("POS_OriginalSubtotalFormat", alter: "المجموع الأصلي للسلة: %@"), currency(subtotal)),
                        mode: .percentage(maxLimit: 100),
                        initialValue: percentageValue,
                        referenceValue: 100,
                        referenceLabel: Language.get("Max", alter: "الحد الأقصى"),
                        primaryActionTitle: Language.get("Apply", alter: "تطبيق")
                    )
                    PPTactileNumberPadSheet(
                        config: config,
                        onCommit: { val in
                            percentageValue = min(100, max(0, val))
                            selectedPercentPreset = percentageValue
                            showTactilePad = false
                        },
                        onDismiss: {
                            showTactilePad = false
                        }
                    )
                } else {
                    let sanitized = fixedValueText.replacingOccurrences(of: ",", with: ".")
                    let currentVal = Double(sanitized) ?? 0.0
                    let config = PPTactileNumberPadConfig(
                        title: Language.get("POS_Discount_Amount", alter: "قيمة الخصم"),
                        subtitle: String(format: Language.get("POS_OriginalSubtotalFormat", alter: "المجموع الأصلي للسلة: %@"), currency(subtotal)),
                        mode: .discount(currency: Language.get("QAR", alter: "ر.ق"), isPercentage: false, maxLimit: subtotal),
                        initialValue: currentVal,
                        referenceValue: subtotal,
                        referenceLabel: Language.get("POS_OriginalSubtotal", alter: "إجمالي السلة"),
                        primaryActionTitle: Language.get("Apply", alter: "تطبيق")
                    )
                    PPTactileNumberPadSheet(
                        config: config,
                        onCommit: { val in
                            let clamped = min(subtotal, max(0, val))
                            fixedValueText = String(format: "%.2f", clamped)
                            selectedFixedPreset = clamped
                            showTactilePad = false
                        },
                        onDismiss: {
                            showTactilePad = false
                        }
                    )
                }
            }
        }
        .posSingleColumnEditor()
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    // MARK: - Subviews

    private var originalSubtotalCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AdminSurface.primary.opacity(0.12))
                    .frame(width: 44, height: 44)
                Image(systemName: "cart.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(AdminSurface.primary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("POS_OriginalSubtotal", alter: "المجموع الأصلي للسلة"))
                    .font(AdminType.caption1)
                    .foregroundColor(AdminSurface.secondaryText)
                Text(currency(subtotal))
                    .font(Font.custom("Beiruti-Bold", size: 20, relativeTo: .title3))
                    .foregroundColor(AdminSurface.primaryText)
                    .monospacedDigit()
            }

            Spacer()
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
    }

    private var discountModeSelector: some View {
        HStack(spacing: 8) {
            ForEach(POSDiscountType.allCases) { type in
                let isSelected = discountType == type
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.75)) {
                        discountType = type
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: type == .percentage ? "percent" : "banknote")
                            .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                        Text(type.title)
                            .font(AdminType.calloutBold)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 40)
                    .foregroundColor(isSelected ? .white : AdminSurface.primaryText)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isSelected ? AdminSurface.primary : AdminSurface.control)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(isSelected ? Color.clear : AdminSurface.hairline)
                    )
                }
            }
        }
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Language.get("POS_QuickDiscountPresets", alter: "خيارات سريعة"))
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if discountType == .percentage {
                        ForEach(percentPresets, id: \.self) { preset in
                            let isSelected = percentageValue == preset
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
                                    percentageValue = preset
                                    selectedPercentPreset = preset
                                }
                            } label: {
                                Text("\(posSafeInt(preset))%")
                                    .font(AdminType.captionBold)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .foregroundColor(isSelected ? .white : AdminSurface.primaryText)
                                    .background(
                                        isSelected ? emeraldColor : AdminSurface.control,
                                        in: Capsule(style: .continuous)
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .stroke(isSelected ? Color.clear : emeraldColor.opacity(0.3), lineWidth: 0.8)
                                    )
                            }
                        }
                    } else {
                        ForEach(fixedPresets, id: \.self) { preset in
                            let isSelected = (Double(fixedValueText) ?? 0) == preset
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.8)) {
                                    fixedValueText = String(format: "%.0f", preset)
                                    selectedFixedPreset = preset
                                }
                            } label: {
                                Text(currency(preset))
                                    .font(AdminType.captionBold)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .foregroundColor(isSelected ? .white : AdminSurface.primaryText)
                                    .background(
                                        isSelected ? emeraldColor : AdminSurface.control,
                                        in: Capsule(style: .continuous)
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .stroke(isSelected ? Color.clear : emeraldColor.opacity(0.3), lineWidth: 0.8)
                                    )
                            }
                        }
                    }
                }
            }
        }
    }

    private var customValueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Language.get("POS_CustomDiscountValue", alter: "القيمة المحددة"))
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)

            if discountType == .percentage {
                HStack(spacing: 12) {
                    Button {
                        if percentageValue > 1 {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            percentageValue = max(1, percentageValue - (percentageValue > 10 ? 5 : 1))
                        }
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 14, weight: .bold))
                            .frame(width: 44, height: 44)
                            .foregroundColor(AdminSurface.primaryText)
                            .background(AdminSurface.control, in: Circle())
                    }
                    .accessibilityLabel(Language.get("POS_A11y_DecreaseDiscount", alter: "تقليل الخصم"))

                    Spacer()

                    HStack(spacing: 2) {
                        Text("\(posSafeInt(percentageValue))")
                            .font(Font.custom("Beiruti-Bold", size: 36, relativeTo: .title))
                            .foregroundColor(AdminSurface.primaryText)
                            .monospacedDigit()
                        Text("%")
                            .font(Font.custom("Beiruti-Bold", size: 22, relativeTo: .title2))
                            .foregroundColor(AdminSurface.secondaryText)
                    }

                    Spacer()

                    Button {
                        showTactilePad = true
                    } label: {
                        Image(systemName: "circle.grid.3x3.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(emeraldColor)
                            .frame(width: 40, height: 40)
                            .background(emeraldColor.opacity(0.12), in: Circle())
                    }
                    .buttonStyle(PlainButtonStyle())
                    .accessibilityLabel(Language.get("POS_A11y_OpenNumberPad", alter: "فتح لوحة الأرقام"))

                    Button {
                        if percentageValue < 100 {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            percentageValue = min(100, percentageValue + (percentageValue >= 10 ? 5 : 1))
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .bold))
                            .frame(width: 44, height: 44)
                            .foregroundColor(.white)
                            .background(AdminSurface.primary, in: Circle())
                    }
                    .accessibilityLabel(Language.get("POS_A11y_IncreaseDiscount", alter: "زيادة الخصم"))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "banknote")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(AdminSurface.secondaryText)

                    TextField("0.00", text: $fixedValueText)
                        .font(Font.custom("Beiruti-Bold", size: 24, relativeTo: .title3))
                        .keyboardType(.decimalPad)
                        .foregroundColor(AdminSurface.primaryText)
                        .multilineTextAlignment(Language.isRTL() ? .trailing : .leading)

                    Text(Language.get("QAR", alter: "ر.ق"))
                        .font(AdminType.calloutBold)
                        .foregroundColor(AdminSurface.secondaryText)

                    if !fixedValueText.isEmpty {
                        Button {
                            fixedValueText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                        .accessibilityLabel(Language.get("POS_A11y_ClearAmount", alter: "مسح المبلغ"))
                    }

                    Button {
                        showTactilePad = true
                    } label: {
                        Image(systemName: "circle.grid.3x3.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(emeraldColor)
                            .padding(7)
                            .background(emeraldColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(PlainButtonStyle())
                    .accessibilityLabel(Language.get("POS_A11y_OpenNumberPad", alter: "فتح لوحة الأرقام"))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
            }
        }
    }

    private var liveCalculationCard: some View {
        VStack(spacing: 10) {
            HStack {
                Text(Language.get("POS_OriginalSubtotal", alter: "المجموع الفرعي:"))
                    .font(AdminType.caption1)
                    .foregroundColor(AdminSurface.secondaryText)
                Spacer()
                Text(currency(subtotal))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.primaryText)
                    .monospacedDigit()
            }

            HStack {
                HStack(spacing: 4) {
                    Text(Language.get("POS_Discount", alter: "الخصم:"))
                        .font(AdminType.caption1)
                    if discountType == .percentage {
                        Text("(\(posSafeInt(percentageValue))%)")
                            .font(AdminType.caption2Bold)
                    }
                }
                .foregroundColor(emeraldColor)

                Spacer()

                Text("-" + currency(calculatedDiscountAmount))
                    .font(AdminType.calloutBold)
                    .foregroundColor(emeraldColor)
                    .monospacedDigit()
            }

            Divider().background(AdminSurface.hairline)

            HStack {
                Text(Language.get("POS_NetTotal", alter: "الإجمالي الصافي للدفع:"))
                    .font(AdminType.calloutBold)
                    .foregroundColor(AdminSurface.primaryText)
                Spacer()
                Text(currency(calculatedNetTotal))
                    .font(Font.custom("Beiruti-Bold", size: 22, relativeTo: .title3))
                    .foregroundColor(AdminSurface.primaryText)
                    .monospacedDigit()
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AdminSurface.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(emeraldColor.opacity(0.35), lineWidth: 1)
        )
    }

    private var actionButtonsSection: some View {
        VStack(spacing: 10) {
            Button {
                guard isValid else { return }
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onApply(draftDiscount)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .bold))
                    Text(Language.get("POS_ApplyDiscount", alter: "تطبيق الخصم") + " (\(currency(calculatedNetTotal)))")
                        .font(AdminType.calloutBold)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 48)
                .foregroundColor(.white)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isValid ? AdminSurface.primary : AdminSurface.secondaryText.opacity(0.4))
                )
            }
            .disabled(!isValid)

            if currentDiscount != nil {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onRemove()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "trash")
                            .font(.system(size: 13, weight: .medium))
                        Text(Language.get("POS_RemoveDiscount", alter: "إزالة الخصم بالكامل"))
                            .font(AdminType.captionBold)
                    }
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }
}

// MARK: - POS Delivery Fee Sheet

struct POSDeliveryFeeSheet: View {
    let subtotal: Double
    let discountAmount: Double
    let currentFee: Double
    let currency: (Double) -> String
    let onApply: (Double) -> Void
    let onRemove: () -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var feeText: String = ""
    @State private var selectedPreset: Double? = nil
    @FocusState private var isFieldFocused: Bool

    private let presets: [Double] = [0, 10, 15, 20, 25, 30, 50]
    private var blueAccent: Color { Color(red: 0.1, green: 0.55, blue: 0.95) }

    private var parsedFee: Double {
        POSMoney.parse(feeText)
    }

    private var calculatedTotal: Double {
        max(0, POSMoney.round(subtotal - discountAmount + parsedFee))
    }

    init(
        subtotal: Double,
        discountAmount: Double,
        currentFee: Double,
        currency: @escaping (Double) -> String,
        onApply: @escaping (Double) -> Void,
        onRemove: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.subtotal = subtotal
        self.discountAmount = discountAmount
        self.currentFee = currentFee
        self.currency = currency
        self.onApply = onApply
        self.onRemove = onRemove
        self.onDismiss = onDismiss

        if currentFee > 0 {
            _feeText = State(initialValue: String(format: "%.2f", currentFee))
            _selectedPreset = State(initialValue: currentFee)
        } else {
            _feeText = State(initialValue: "")
            _selectedPreset = State(initialValue: 0)
        }
    }

    var body: some View {
        NavigationView {
            ZStack {
                AdminSurface.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 12) {
                        // 1. Live Telemetry Summary Card
                        telemetrySummaryCard

                        // 2. Presets Grid / Row
                        presetsSection

                        // 3. Custom Fee Input & Steppers
                        customValueSection


                    }
                    .padding(16)
                }
                .posScrollDismissesKeyboardCompat()
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actionSection
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(AdminSurface.surface)
                    .overlay(alignment: .top) { Rectangle().fill(AdminSurface.hairline.opacity(0.35)).frame(height: 1) }
            }
            .navigationTitle(Language.get("POS_DeliveryFee_Title", alter: "رسوم التوصيل"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(Language.get("POS_DeliveryFee_Title", alter: "رسوم التوصيل"))
                        .font(PPBrandFont.bold(18, relativeTo: .headline))
                        .foregroundStyle(AdminSurface.primaryText)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onDismiss) {
                        Text(Language.get("Close", alter: "إغلاق"))
                            .font(AdminType.bodyBold)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var telemetrySummaryCard: some View {
        VStack(spacing: 10) {
            HStack {
                Text(Language.get("POS_Subtotal", alter: "المجموع الفرعي"))
                    .font(AdminType.subheadline)
                    .foregroundColor(AdminSurface.secondaryText)
                Spacer()
                Text(currency(subtotal))
                    .font(AdminType.subheadlineBold)
                    .foregroundColor(AdminSurface.primaryText)
                    .environment(\.layoutDirection, .leftToRight)
            }

            if discountAmount > 0 {
                HStack {
                    Text(Language.get("POS_Discount", alter: "الخصم"))
                        .font(AdminType.subheadline)
                        .foregroundColor(Color(uiColor: .systemGreen))
                    Spacer()
                    Text("−" + currency(discountAmount))
                        .font(AdminType.subheadlineBold)
                        .foregroundColor(Color(uiColor: .systemGreen))
                        .environment(\.layoutDirection, .leftToRight)
                }
            }

            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "box.truck.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(blueAccent)
                    Text(Language.get("POS_DeliveryFee", alter: "رسوم التوصيل"))
                        .font(AdminType.subheadlineBold)
                        .foregroundColor(blueAccent)
                }
                Spacer()
                Text(parsedFee > 0 ? "+" + currency(parsedFee) : Language.get("POS_DeliveryFee_Free", alter: "مجاني"))
                    .font(AdminType.subheadlineBold)
                    .foregroundColor(parsedFee > 0 ? blueAccent : AdminSurface.secondaryText)
                    .environment(\.layoutDirection, .leftToRight)
            }

            Divider().background(AdminSurface.hairline)

            HStack(alignment: .firstTextBaseline) {
                Text(Language.get("POS_Checkout_AmountDue", alter: "إجمالي الطلب"))
                    .font(AdminType.headlineBold)
                    .foregroundColor(AdminSurface.primaryText)
                Spacer()
                Text(currency(calculatedTotal))
                    .font(Font.custom("Beiruti-Bold", size: 24, relativeTo: .title2))
                    .foregroundColor(AdminSurface.primary)
                    .monospacedDigit()
                    .environment(\.layoutDirection, .leftToRight)
            }
        }
        .padding(16)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(blueAccent.opacity(0.2), lineWidth: 1)
        )
    }

    private var presetsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Language.get("POS_DeliveryFee_Presets", alter: "القيم السريعة"))
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 75), spacing: 8)], spacing: 8) {
                ForEach(presets, id: \.self) { preset in
                    let isSelected: Bool = {
                        if let sel = selectedPreset {
                            return POSMoney.matches(sel, preset)
                        }
                        return POSMoney.matches(parsedFee, preset)
                    }()

                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        selectedPreset = preset
                        if preset == 0 {
                            feeText = "0.00"
                        } else {
                            feeText = String(format: "%.2f", preset)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if preset == 0 {
                                Text(Language.get("POS_DeliveryFee_Free", alter: "مجاني"))
                                    .font(AdminType.footnoteBold)
                            } else {
                                Text(String(format: "%.0f", preset))
                                    .font(AdminType.subheadlineBold)
                                Text(Language.get("QAR", alter: "ر.ق"))
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .foregroundColor(isSelected ? .white : AdminSurface.primaryText)
                        .background(
                            isSelected ? blueAccent : AdminSurface.control,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(isSelected ? Color.clear : AdminSurface.hairline, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var customValueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Language.get("POS_DeliveryFee_CustomAmount", alter: "مبلغ مخصص"))
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)

            HStack(spacing: 12) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    let next = max(0, parsedFee - 5)
                    selectedPreset = nil
                    feeText = String(format: "%.2f", next)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(AdminSurface.primaryText)
                        .frame(width: 44, height: 48)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                HStack(spacing: 8) {
                    Image(systemName: "box.truck.fill")
                        .foregroundColor(blueAccent)
                        .font(.system(size: 18))

                    TextField("0.00", text: $feeText)
                        .font(Font.custom("Beiruti-Bold", size: 26, relativeTo: .title2))
                        .keyboardType(.decimalPad)
                        .foregroundColor(AdminSurface.primaryText)
                        .multilineTextAlignment(Language.isRTL() ? .trailing : .leading)
                        .focused($isFieldFocused)
                        .onChange(of: feeText) { newText in
                            let val = POSMoney.parse(newText)
                            selectedPreset = presets.first { POSMoney.matches($0, val) }
                        }

                    Text(Language.get("QAR", alter: "ر.ق"))
                        .font(AdminType.calloutBold)
                        .foregroundColor(AdminSurface.secondaryText)

                    if !feeText.isEmpty {
                        Button {
                            feeText = ""
                            selectedPreset = 0
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 48)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isFieldFocused ? blueAccent : AdminSurface.hairline, lineWidth: 1)
                )

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    let next = parsedFee + 5
                    selectedPreset = nil
                    feeText = String(format: "%.2f", next)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(AdminSurface.primaryText)
                        .frame(width: 44, height: 48)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var actionSection: some View {
        VStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onApply(parsedFee)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                    Text(Language.get("POS_DeliveryFee_Apply", alter: "تطبيق رسوم التوصيل"))
                }
                .font(AdminType.bodyBold)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 52)
                .background(blueAccent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)

            if currentFee > 0 || parsedFee > 0 {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onRemove()
                } label: {
                    Text(Language.get("POS_DeliveryFee_Clear", alter: "إلغاء رسوم التوصيل (مجاناً)"))
                        .font(AdminType.subheadlineBold)
                        .foregroundColor(AdminSurface.danger)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(AdminSurface.hairline, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Keyboard Dismissal Helper

extension View {
    @ViewBuilder
    func posScrollDismissesKeyboardCompat() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollDismissesKeyboard(.interactively)
        } else {
            self
        }
    }
}

// MARK: - Catalog Lens

struct POSCategoryLensSheet: View {
    @ObservedObject var viewModel: POSFastSellViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        NavigationView {
            ZStack {
                AdminSurface.background.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: AdminSpacing.md) {
                        HStack(spacing: AdminSpacing.sm) {
                            ZStack {
                                RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                                    .fill(AdminSurface.primarySoft)
                                    .frame(width: 48, height: 48)
                                Image(systemName: "scope")
                                    .font(.system(size: 21, weight: .semibold))
                                    .foregroundColor(AdminSurface.primary)
                            }

                            VStack(alignment: .leading, spacing: 1) {
                                Text(Language.get("POS_CategoryLens_Title", alter: "عدسة الكتالوج"))
                                    .font(AdminType.title2)
                                    .foregroundColor(AdminSurface.primaryText)
                                Text(Language.get("POS_CategoryLens_Subtitle", alter: "اختر نطاقاً واحداً للبحث من دون تغيير محتوى السلة."))
                                    .font(AdminType.caption)
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            Spacer(minLength: AdminSpacing.xs)

                            Button { dismiss() } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(AdminSurface.primary)
                                    .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                                    .background(AdminSurface.control, in: Circle())
                            }
                            .accessibilityLabel(Language.get("POS_Close", alter: "إغلاق"))
                        }
                        .accessibilityElement(children: .contain)

                        VStack(spacing: AdminSpacing.sm) {
                            ForEach(POSCatalogFilter.allCases) { filter in
                                categoryRow(filter)
                            }
                        }
                    }
                    .padding(AdminSpacing.screenMargin)
                }
            }
            .navigationBarHidden(true)
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func categoryRow(_ filter: POSCatalogFilter) -> some View {
        let selected = viewModel.catalogFilter == filter
        let count = viewModel.count(for: filter)

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            if reduceMotion {
                viewModel.catalogFilter = filter
            } else {
                withAnimation(AdminAnimation.standard) {
                    viewModel.catalogFilter = filter
                }
            }
            dismiss()
        } label: {
            HStack(spacing: AdminSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous)
                        .fill(filter.accentColor.opacity(selected ? 0.18 : 0.10))
                        .frame(width: 46, height: 46)
                    Image(systemName: filter.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(filter.accentColor)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(Language.get(filter.titleKey, alter: filter.fallbackTitle))
                        .font(AdminType.headline)
                        .foregroundColor(AdminSurface.primaryText)
                    Text(String(format: Language.get("POS_CategoryLens_Count_Format", alter: "%ld منتج متاح"), count))
                        .font(AdminType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                        .monospacedDigit()
                }

                Spacer()

                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(filter.accentColor)
                        .accessibilityLabel(Language.get("POS_CategoryLens_Selected", alter: "النطاق المحدد"))
                } else {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(AdminSurface.secondaryText)
                }
            }
            .padding(.horizontal, AdminSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.large, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AdminRadius.large, style: .continuous)
                    .stroke(selected ? filter.accentColor.opacity(0.45) : AdminSurface.hairline, lineWidth: selected ? AdminStroke.medium : AdminStroke.thin)
            )
        }
        .buttonStyle(PlainButtonStyle())
        .accessibilityValue(selected ? Language.get("POS_CategoryLens_Selected", alter: "النطاق المحدد") : "")
    }
}

// MARK: - Barcode Scanner Centralized
// POSBarcodeScannerScreen, POSBarcodeCameraView, and ScannerViewController are centralized in AdminSharedComponents.swift for app-wide reuse across all barcode fields.



// MARK: - POS Deep Diagnostic Logging Inspector

extension PPPOSLogEntry: Identifiable {
    public var id: String { entryID }
}

extension PPPOSLogLevel {
    var localizedTitle: String {
        switch self {
        case .debug: return "Debug"
        case .info: return Language.get("POS_DeepLog_Infos", alter: "معلومات")
        case .warning: return Language.get("POS_DeepLog_Warnings", alter: "تحذيرات")
        case .error: return Language.get("POS_DeepLog_Errors", alter: "أخطاء")
        @unknown default: return "Log"
        }
    }

    var themeColor: Color {
        switch self {
        case .debug: return Color.gray
        case .info: return Color.blue
        case .warning: return Color.orange
        case .error: return Color.red
        @unknown default: return Color.gray
        }
    }

    var badgeIcon: String {
        switch self {
        case .debug: return "ant.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        @unknown default: return "circle.fill"
        }
    }
}

@MainActor
final class POSDeepLogViewModel: ObservableObject {
    @Published var entries: [PPPOSLogEntry] = []
    @Published var searchText: String = ""
    @Published var selectedLevel: PPPOSLogLevel? = nil
    @Published var selectedCategory: String? = nil
    @Published var totalCount: Int = 0
    @Published var infoCount: Int = 0
    @Published var warningCount: Int = 0
    @Published var errorCount: Int = 0
    @Published var activeBranch: String = ""
    @Published var lastLatencyMs: Int = 0
    @Published var showCopiedToast: Bool = false

    init() {
        refresh()
    }

    func refresh() {
        let all = PPPOSLogger.shared().allEntries()
        self.entries = all
        let summary = PPPOSLogger.shared().diagnosticSummary()
        // Key names must match `-[PPPOSLogger diagnosticSummary]` exactly.
        // `totalCount`, `activeBranch` and `lastLatencyMs` are not in that
        // contract, so the branch and latency tiles silently rendered "all"
        // and "--" forever regardless of real activity.
        self.totalCount = summary["totalLogs"] as? Int ?? all.count
        self.infoCount = summary["infoCount"] as? Int ?? 0
        self.warningCount = summary["warningCount"] as? Int ?? 0
        self.errorCount = summary["errorCount"] as? Int ?? 0
        self.lastLatencyMs = summary["lastCheckoutDurationMs"] as? Int ?? 0
        // The logger has no branch concept; the branch context is the honest
        // source for the branch tile.
        let branch = BranchContextStore.shared.activeBranch
        self.activeBranch = (branch?.code.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? branch?.branchID
            ?? ""
    }

    var availableCategories: [String] {
        let set = Set(entries.map { $0.category }).filter { !$0.isEmpty }
        return set.sorted()
    }

    var filteredEntries: [PPPOSLogEntry] {
        entries.filter { entry in
            if let lvl = selectedLevel, entry.level != lvl {
                return false
            }
            if let cat = selectedCategory, entry.category != cat {
                return false
            }
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !query.isEmpty {
                let eventMatch = entry.event.lowercased().contains(query)
                let msgMatch = entry.message.lowercased().contains(query)
                let catMatch = entry.category.lowercased().contains(query)
                let traceMatch = entry.traceID?.lowercased().contains(query) ?? false
                return eventMatch || msgMatch || catMatch || traceMatch
            }
            return true
        }
    }

    func clearLogs() {
        PPPOSLogger.shared().clearLogs()
        refresh()
    }

    @MainActor
    func copyAllLogs() {
        let text = PPPOSLogger.shared().exportLogsAsPlainText()
        UIPasteboard.general.string = text
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            showCopiedToast = true
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self?.showCopiedToast = false
            }
        }
    }

    func exportText() -> String {
        return PPPOSLogger.shared().exportLogsAsPlainText()
    }
}

struct POSDeepLogInspectorView: View {
    @StateObject private var viewModel = POSDeepLogViewModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSharing = false

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }()

    var body: some View {
        NavigationView {
            ZStack(alignment: .bottom) {
                AdminSurface.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    headerView
                    kpiSummaryView
                    searchAndFilterBar
                    Divider().background(AdminSurface.hairline)

                    if viewModel.filteredEntries.isEmpty {
                        emptyStateView
                    } else {
                        logListView
                    }
                }

                if viewModel.showCopiedToast {
                    copiedToastBanner
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .padding(.bottom, AdminSpacing.lg)
                }
            }
            .navigationBarHidden(true)
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            .onReceive(
                NotificationCenter.default
                    .publisher(for: NSNotification.Name.PPPOSLogDidAppend)
            ) { _ in
                viewModel.refresh()
            }
            .sheet(isPresented: $isSharing) {
                POSDeepLogActivityShareSheet(text: viewModel.exportText())
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private var headerView: some View {
        HStack(spacing: AdminSpacing.sm) {
            ZStack {
                RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                    .fill(AdminSurface.primarySoft)
                    .frame(width: 44, height: 44)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(AdminSurface.primary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("POS_DeepLog_Title", alter: "سجل التشخيص المباشر"))
                    .font(AdminType.title3)
                    .foregroundColor(AdminSurface.primaryText)
                Text(Language.get("POS_DeepLog_Subtitle", alter: "مراقبة فورية لأحداث البيع، المخزون، والاتصال بالخادم"))
                    .font(AdminType.caption)
                    .foregroundColor(AdminSurface.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: AdminSpacing.xs)

            // Copy button
            Button {
                viewModel.copyAllLogs()
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(AdminSurface.primary)
                    .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                    .background(AdminSurface.control, in: Circle())
                    .overlay(Circle().stroke(AdminSurface.hairline, lineWidth: AdminStroke.thin))
            }
            .accessibilityLabel(Language.get("POS_DeepLog_CopyAll", alter: "نسخ السجل بالكامل"))

            // Share button
            Button {
                isSharing = true
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(AdminSurface.primary)
                    .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                    .background(AdminSurface.control, in: Circle())
                    .overlay(Circle().stroke(AdminSurface.hairline, lineWidth: AdminStroke.thin))
            }
            .accessibilityLabel(Language.get("POS_DeepLog_Share", alter: "مشاركة"))

            // Clear button
            Button {
                promptClearLogsConfirmation()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Color.red)
                    .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                    .background(Color.red.opacity(0.10), in: Circle())
                    .overlay(Circle().stroke(Color.red.opacity(0.25), lineWidth: AdminStroke.thin))
            }
            .accessibilityLabel(Language.get("POS_DeepLog_Clear", alter: "مسح السجل"))

            // Close button
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(AdminSurface.primary)
                    .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                    .background(AdminSurface.control, in: Circle())
                    .overlay(Circle().stroke(AdminSurface.hairline, lineWidth: AdminStroke.thin))
            }
            .accessibilityLabel(Language.get("POS_Close", alter: "إغلاق"))
        }
        .padding(.horizontal, AdminSpacing.base)
        .padding(.vertical, AdminSpacing.sm)
        .background(AdminSurface.surface)
        .overlay(
            Rectangle()
                .fill(AdminSurface.hairline)
                .frame(height: AdminStroke.hairline),
            alignment: .bottom
        )
    }

    private var kpiSummaryView: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: AdminSpacing.sm) {
                kpiCard(
                    title: Language.get("POS_DeepLog_Total", alter: "إجمالي السجلات"),
                    value: "\(viewModel.totalCount)",
                    icon: "list.bullet.rectangle",
                    color: AdminSurface.primary
                )
                kpiCard(
                    title: Language.get("POS_DeepLog_Infos", alter: "معلومات"),
                    value: "\(viewModel.infoCount)",
                    icon: "info.circle.fill",
                    color: Color.blue
                )
                kpiCard(
                    title: Language.get("POS_DeepLog_Warnings", alter: "تحذيرات"),
                    value: "\(viewModel.warningCount)",
                    icon: "exclamationmark.triangle.fill",
                    color: Color.orange
                )
                kpiCard(
                    title: Language.get("POS_DeepLog_Errors", alter: "أخطاء"),
                    value: "\(viewModel.errorCount)",
                    icon: "xmark.octagon.fill",
                    color: Color.red
                )
                kpiCard(
                    title: Language.get("POS_DeepLog_ActiveBranch", alter: "الفرع النشط"),
                    value: viewModel.activeBranch.isEmpty ? "all" : viewModel.activeBranch,
                    icon: "building.2.fill",
                    color: AdminSurface.primary
                )
                kpiCard(
                    title: Language.get("POS_DeepLog_LastLatency", alter: "زمن المعاملة الأخير"),
                    value: viewModel.lastLatencyMs > 0 ? "\(viewModel.lastLatencyMs) ms" : "--",
                    icon: "stopwatch.fill",
                    color: viewModel.lastLatencyMs > 1000 ? Color.orange : Color.green
                )
            }
            .padding(.horizontal, AdminSpacing.base)
            .padding(.vertical, AdminSpacing.xs)
        }
        .background(AdminSurface.surface)
    }

    private func kpiCard(title: String, value: String, icon: String, color: Color) -> some View {
        HStack(spacing: AdminSpacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(color)

            VStack(alignment: .leading, spacing: 0) {
                Text(value)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(AdminSurface.primaryText)
                Text(title)
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, AdminSpacing.sm)
        .padding(.vertical, AdminSpacing.xs)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.small, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.small, style: .continuous)
                .stroke(AdminSurface.hairline, lineWidth: AdminStroke.thin)
        )
    }

    private var searchAndFilterBar: some View {
        VStack(spacing: AdminSpacing.xs) {
            // Search field
            HStack(spacing: AdminSpacing.xs) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AdminSurface.secondaryText)

                TextField(
                    Language.get("POS_DeepLog_SearchPlaceholder", alter: "بحث في الأحداث، الرموز، أو التفاصيل..."),
                    text: $viewModel.searchText
                )
                .font(AdminType.caption)
                .foregroundColor(AdminSurface.primaryText)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)

                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    .accessibilityLabel(Language.get("POS_A11y_ClearSearchField", alter: "مسح البحث"))
                }
            }
            .padding(.horizontal, AdminSpacing.sm)
            .frame(height: 34)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.small, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AdminRadius.small, style: .continuous)
                    .stroke(AdminSurface.hairline, lineWidth: AdminStroke.thin)
            )

            // Severity & Category Filter Rows
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AdminSpacing.xs) {
                    // All Levels
                    filterPill(
                        title: Language.get("All", alter: "الكل"),
                        isSelected: viewModel.selectedLevel == nil,
                        color: AdminSurface.primary
                    ) {
                        viewModel.selectedLevel = nil
                    }

                    // Level pills
                    filterPill(
                        title: PPPOSLogLevel.info.localizedTitle,
                        isSelected: viewModel.selectedLevel == .info,
                        color: PPPOSLogLevel.info.themeColor
                    ) {
                        viewModel.selectedLevel = (viewModel.selectedLevel == .info ? nil : .info)
                    }

                    filterPill(
                        title: PPPOSLogLevel.warning.localizedTitle,
                        isSelected: viewModel.selectedLevel == .warning,
                        color: PPPOSLogLevel.warning.themeColor
                    ) {
                        viewModel.selectedLevel = (viewModel.selectedLevel == .warning ? nil : .warning)
                    }

                    filterPill(
                        title: PPPOSLogLevel.error.localizedTitle,
                        isSelected: viewModel.selectedLevel == .error,
                        color: PPPOSLogLevel.error.themeColor
                    ) {
                        viewModel.selectedLevel = (viewModel.selectedLevel == .error ? nil : .error)
                    }

                    Divider()
                        .frame(height: 16)
                        .padding(.horizontal, AdminSpacing.xxs)

                    // Category pills
                    if !viewModel.availableCategories.isEmpty {
                        ForEach(viewModel.availableCategories, id: \.self) { cat in
                            filterPill(
                                title: "#\(cat)",
                                isSelected: viewModel.selectedCategory == cat,
                                color: AdminSurface.primary
                            ) {
                                viewModel.selectedCategory = (viewModel.selectedCategory == cat ? nil : cat)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, AdminSpacing.base)
        .padding(.vertical, AdminSpacing.xs)
        .background(AdminSurface.surface)
    }

    private func filterPill(title: String, isSelected: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                .foregroundColor(isSelected ? .white : AdminSurface.primaryText)
                .padding(.horizontal, AdminSpacing.sm)
                .padding(.vertical, 5)
                .background(
                    isSelected ? color : AdminSurface.control,
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .stroke(isSelected ? color : AdminSurface.hairline, lineWidth: AdminStroke.thin)
                )
        }
    }

    private var logListView: some View {
        ScrollView {
            LazyVStack(spacing: AdminSpacing.sm) {
                ForEach(viewModel.filteredEntries) { entry in
                    POSDeepLogEntryCard(entry: entry, timeFormatter: Self.timeFormatter)
                }
            }
            .padding(.horizontal, AdminSpacing.base)
            .padding(.vertical, AdminSpacing.sm)
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: AdminSpacing.md) {
            Spacer()
            ZStack {
                Circle()
                    .fill(AdminSurface.primarySoft)
                    .frame(width: 72, height: 72)
                Image(systemName: "terminal")
                    .font(.system(size: 32, weight: .medium))
                    .foregroundColor(AdminSurface.primary)
            }

            VStack(spacing: AdminSpacing.xxs) {
                Text(Language.get("POS_DeepLog_EmptyTitle", alter: "لا توجد سجلات بعد"))
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.primaryText)
                Text(Language.get("POS_DeepLog_EmptySubtitle", alter: "ستظهر أحداث وعمليات نقطة البيع هنا فور حدوثها."))
                    .font(AdminType.caption)
                    .foregroundColor(AdminSurface.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, AdminSpacing.xl)
            }
            Spacer()
        }
    }

    private var copiedToastBanner: some View {
        HStack(spacing: AdminSpacing.xs) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(.green)
            Text(Language.get("POS_DeepLog_CopiedToast", alter: "تم نسخ السجل إلى الحافظة"))
                .font(AdminType.captionBold)
                .foregroundColor(.white)
        }
        .padding(.horizontal, AdminSpacing.base)
        .padding(.vertical, AdminSpacing.sm)
        .background(Color.black.opacity(0.85), in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
    }

    // MARK: - Clear Logs Confirmation (PPAlertHelper)

    private func promptClearLogsConfirmation() {
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("POS_DeepLog_Clear", alter: "مسح السجل"),
            subtitle: Language.get("POS_DeepLog_Clear_Confirm", alter: "هل أنت متأكد من رغبتك في مسح جميع سجلات تشخيص نقاط البيع اللحظية؟"),
            confirmButton: Language.get("Delete", alter: "مسح"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "trash.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                viewModel.clearLogs()
            },
            cancelBlock: nil
        )
    }
}

struct POSDeepLogEntryCard: View {
    let entry: PPPOSLogEntry
    let timeFormatter: DateFormatter

    @State private var isMetadataExpanded = false
    @State private var copiedTrace = false
    @State private var copiedJSON = false

    var body: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.xs) {
            // Header Row: Level + Category + Timestamp + Duration
            HStack(spacing: AdminSpacing.xs) {
                // Level Pill
                HStack(spacing: 3) {
                    Image(systemName: entry.level.badgeIcon)
                        .font(.system(size: 9, weight: .bold))
                    Text(entry.levelString.uppercased())
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                }
                .foregroundColor(entry.level.themeColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(entry.level.themeColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(entry.level.themeColor.opacity(0.25), lineWidth: AdminStroke.thin)
                )

                // Category Tag
                Text("#\(entry.category)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(AdminSurface.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                Spacer()

                // Latency / Duration badge if applicable
                if entry.durationMs > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "timer")
                            .font(.system(size: 9))
                        Text("\(entry.durationMs)ms")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                    }
                    .foregroundColor(entry.durationMs > 1000 ? .orange : AdminSurface.secondaryText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(AdminSurface.control, in: Capsule())
                }

                // Timestamp
                Text(timeFormatter.string(from: entry.timestamp))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(AdminSurface.secondaryText)
            }

            // Event Name
            Text(entry.event)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(AdminSurface.primaryText)

            // Message
            Text(entry.message)
                .font(AdminType.caption)
                .foregroundColor(AdminSurface.primaryText.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)

            // Trace ID row (if available)
            if let trace = entry.traceID, !trace.isEmpty {
                HStack(spacing: AdminSpacing.xxs) {
                    Text("trace:")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(trace)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(AdminSurface.primary)
                        .lineLimit(1)

                    Button {
                        UIPasteboard.general.string = trace
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        copiedTrace = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedTrace = false
                        }
                    } label: {
                        Image(systemName: copiedTrace ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 9))
                            .foregroundColor(copiedTrace ? .green : AdminSurface.secondaryText)
                    }
                    .accessibilityLabel(Language.get("POS_A11y_CopyTrace", alter: "نسخ معرّف التتبع"))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }

            // Metadata Drawer
            if !entry.metadata.isEmpty {
                VStack(alignment: .leading, spacing: AdminSpacing.xxs) {
                    Button {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                            isMetadataExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: AdminSpacing.xxs) {
                            Image(systemName: isMetadataExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                            Text("Metadata (\(entry.metadata.count))")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                            Spacer()
                        }
                        .foregroundColor(AdminSurface.primary)
                    }

                    if isMetadataExpanded {
                        VStack(alignment: .trailing, spacing: AdminSpacing.xxs) {
                            Button {
                                UIPasteboard.general.string = entry.jsonString()
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                copiedJSON = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    copiedJSON = false
                                }
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: copiedJSON ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 9))
                                    Text(copiedJSON ? Language.get("Copied", alter: "تم النسخ") : Language.get("Copy", alter: "نسخ"))
                                        .font(.system(size: 9, weight: .medium))
                                }
                                .foregroundColor(copiedJSON ? .green : AdminSurface.secondaryText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                            }

                            Text(entry.jsonString())
                                .font(.system(size: 10, weight: .regular, design: .monospaced))
                                .foregroundColor(Color(white: 0.85))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .padding(AdminSpacing.sm)
                        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: AdminRadius.small, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: AdminRadius.small, style: .continuous)
                                .stroke(Color.white.opacity(0.1), lineWidth: AdminStroke.thin)
                        )
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(AdminSpacing.sm)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                .stroke(
                    entry.level == .error ? Color.red.opacity(0.35) : (entry.level == .warning ? Color.orange.opacity(0.35) : AdminSurface.hairline),
                    lineWidth: entry.level == .error || entry.level == .warning ? AdminStroke.medium : AdminStroke.thin
                )
        )
    }
}

struct POSDeepLogActivityShareSheet: UIViewControllerRepresentable {
    let text: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        if let popover = controller.popoverPresentationController {
            popover.permittedArrowDirections = []
            if let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap({ $0.windows }).first(where: { $0.isKeyWindow }) {
                popover.sourceView = window
                popover.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 0, height: 0)
            }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - POS Price Reconciliation Sheet (NextGen Category-Defining Redesign)

private struct POSReconcilePressStyle: ButtonStyle {
    var scale: CGFloat = 0.98
    var pressedOpacity: CGFloat = 0.92
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? pressedOpacity : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.8), value: configuration.isPressed)
    }
}

struct POSPriceReconciliationSheet: View {
    let discrepancy: POSPriceDiscrepancyItem
    var cartItem: POSCartItem? = nil
    var currentCartTotal: Double = 0.0
    let onApplyAuthoritativePrice: () -> Void
    let onRemoveItem: () -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    // Financial Metrics
    private var priceDiff: Double {
        discrepancy.authoritativePrice - discrepancy.submittedPrice
    }

    private var isPriceIncrease: Bool {
        priceDiff > 0
    }

    private var quantity: Int {
        cartItem?.quantity ?? 1
    }

    private var lineDiff: Double {
        priceDiff * Double(quantity)
    }

    private var projectedCartTotal: Double {
        max(0, currentCartTotal + lineDiff)
    }

    private var percentageChange: Double {
        guard discrepancy.submittedPrice > 0 else { return 0 }
        return (abs(priceDiff) / discrepancy.submittedPrice) * 100.0
    }

    // Dynamic Polarity Theme
    private var primaryThemeColor: Color {
        isPriceIncrease
            ? Color(red: 0.98, green: 0.58, blue: 0.12)
            : Color(red: 0.08, green: 0.76, blue: 0.52)
    }

    private var secondaryThemeColor: Color {
        isPriceIncrease
            ? Color(red: 0.94, green: 0.36, blue: 0.20)
            : Color(red: 0.05, green: 0.62, blue: 0.55)
    }

    private var rosePrimary: Color {
        Color(red: 0.92, green: 0.25, blue: 0.36)
    }

    private var resolvedImageURL: URL? {
        if let accessory = cartItem?.accessory {
            if let url = PetAccessory.firstImageURL(for: accessory) {
                return url
            }
            for candidate in accessory.pos_safeImageURLs {
                let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, let url = URL(string: trimmed) {
                    return url
                }
            }
        }
        return nil
    }

    private func formatCurrency(_ value: Double) -> String {
        guard value.isFinite else {
            return String(format: "0.00 %@", Language.get("QAR", alter: "ر.ق"))
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = "QAR"
        formatter.locale = Locale(identifier: Language.isRTL() ? "ar_QA" : "en_QA")
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f %@", value, Language.get("QAR", alter: "ر.ق"))
    }

    var body: some View {
        ZStack {
            AdminSurface.background
                .ignoresSafeArea()

            RadialGradient(
                colors: [
                    primaryThemeColor.opacity(colorScheme == .dark ? 0.12 : 0.06),
                    Color.clear
                ],
                center: .top,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.secondary.opacity(0.26))
                    .frame(width: 38, height: 5)
                    .padding(.top, 10)
                    .padding(.bottom, 12)

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 16) {
                        headerNavigationRail
                        headlineBlock
                        productIdentificationPod
                        transformationChamber
                        cartImpactLedger
                        Spacer(minLength: 12)
                    }
                    .padding(.horizontal, 20)
                }

                bottomActionLaunchers
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 20)
                    .background(
                        AdminSurface.background
                            .opacity(0.96)
                            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.05), radius: 12, x: 0, y: -4)
                    )
            }
            .frame(maxWidth: 560)
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .presentationDetents([.fraction(0.85), .large])
        .presentationDragIndicator(.hidden)
    }

    // MARK: - Subviews

    private var headerNavigationRail: some View {
        HStack(alignment: .center) {
            HStack(spacing: 6) {
                Circle()
                    .fill(primaryThemeColor)
                    .frame(width: 8, height: 8)
                    .shadow(color: primaryThemeColor.opacity(0.8), radius: 4, x: 0, y: 0)

                Image(systemName: isPriceIncrease ? "chart.line.uptrend.xyaxis" : "tag.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(primaryThemeColor)

                Text(isPriceIncrease
                     ? Language.get("POS_PriceAuditBadge", alter: "تدقيق السعر السحابي")
                     : Language.get("POS_PriceMarkdownBadge", alter: "تخفيض سعر معتمد"))
                    .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption))
                    .foregroundColor(primaryThemeColor)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(primaryThemeColor.opacity(0.12))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(primaryThemeColor.opacity(0.24), lineWidth: 1)
            )

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onDismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundColor(AdminSurface.secondaryText.opacity(0.7))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(POSReconcilePressStyle(scale: 0.92))
            .accessibilityLabel(Language.get("Close", alter: "إغلاق"))
        }
    }

    private var headlineBlock: some View {
        VStack(spacing: 6) {
            Text(Language.get("POS_PriceDiscrepancyTitle", alter: "تحديث السعر المعتمد"))
                .font(Font.custom("Beiruti-Bold", size: 24, relativeTo: .title2))
                .foregroundColor(AdminSurface.primaryText)
                .multilineTextAlignment(.center)

            Text(Language.get("POS_PriceDiscrepancySubtitle", alter: "تم رصد اختلاف بين السعر المسجل في السلة والسعر الرسمي المعتمد في الخادم."))
                .font(Font.custom("Beiruti-Regular", size: 13, relativeTo: .subheadline))
                .foregroundColor(AdminSurface.secondaryText)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.horizontal, 10)
        }
        .frame(maxWidth: .infinity)
    }

    private var productIdentificationPod: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(AdminSurface.control)

                if let url = resolvedImageURL {
                    AdminRemoteImage(
                        url: url,
                        contentMode: .fill,
                        targetSize: CGSize(width: 130, height: 130)
                    ) {
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 22))
                            .foregroundColor(AdminSurface.secondaryText.opacity(0.6))
                    }
                    .frame(width: 62, height: 62)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(size: 22))
                        .foregroundColor(AdminSurface.secondaryText.opacity(0.6))
                }
            }
            .frame(width: 62, height: 62)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(AdminSurface.hairline, lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(discrepancy.productName.isEmpty ? (cartItem?.accessory.name ?? discrepancy.productID) : discrepancy.productName)
                    .font(Font.custom("Beiruti-Bold", size: 15, relativeTo: .body))
                    .foregroundColor(AdminSurface.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    HStack(spacing: 3) {
                        Image(systemName: "multiply")
                            .font(.system(size: 9, weight: .bold))
                        Text("\(quantity)")
                            .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(AdminSurface.control, in: Capsule(style: .continuous))
                    .foregroundColor(AdminSurface.primaryText)

                    if let unitName = cartItem?.localizedGroupName, !unitName.isEmpty {
                        Text(unitName)
                            .font(Font.custom("Beiruti-Regular", size: 11, relativeTo: .caption2))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(AdminSurface.control, in: Capsule(style: .continuous))
                            .foregroundColor(AdminSurface.secondaryText)
                    }

                    if let accessory = cartItem?.accessory {
                        if accessory.pos_hasRealColor, let colour = accessory.pos_variantColor {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Color(uiColor: colour.uiColor))
                                    .frame(width: 10, height: 10)
                                    .overlay(
                                        Circle().strokeBorder(
                                            colour.requiresContrastBorder
                                                ? AdminSurface.primaryText.opacity(0.35)
                                                : Color.clear,
                                            lineWidth: 0.8
                                        )
                                    )
                                Text(colour.localizedName)
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(AdminSurface.control, in: Capsule(style: .continuous))
                            .foregroundColor(AdminSurface.secondaryText)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(colour.accessibilityName)
                        } else if (accessory.belongsToVariantFamily || accessory.isVariant) && !accessory.isLivePet {
                            HStack(spacing: 4) {
                                if !accessory.pos_variantShortBadge.isEmpty {
                                    Text(accessory.pos_variantShortBadge)
                                        .font(.system(size: 9, weight: .bold, design: .rounded))
                                        .foregroundColor(AdminSurface.primary)
                                } else {
                                    Image(systemName: accessory.pos_variantDimension.sfSymbolName)
                                        .font(.system(size: 8))
                                        .foregroundColor(AdminSurface.secondaryText)
                                }
                                Text(accessory.pos_variantDisplayName)
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(AdminSurface.control, in: Capsule(style: .continuous))
                            .foregroundColor(AdminSurface.secondaryText)
                        }
                    }

                    if let code = cartItem?.accessory.barcode ?? cartItem?.accessory.sku, !code.isEmpty {
                        Text(code)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(AdminSurface.control, in: Capsule(style: .continuous))
                            .foregroundColor(AdminSurface.secondaryText)
                            .lineLimit(1)
                    }

                    Spacer()
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(AdminSurface.hairline, lineWidth: 1)
        )
    }

    private var transformationChamber: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                // Cart Price (Old)
                VStack(spacing: 6) {
                    Text(Language.get("POS_OldPriceBadge", alter: "السعر السابق"))
                        .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2))
                        .foregroundColor(AdminSurface.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(AdminSurface.control, in: Capsule(style: .continuous))

                    Text(formatCurrency(discrepancy.submittedPrice))
                        .font(Font.custom("Beiruti-Bold", size: 16, relativeTo: .body))
                        .strikethrough(color: Color.secondary.opacity(0.8))
                        .foregroundColor(AdminSurface.secondaryText.opacity(0.85))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text(Language.get("POS_PreviousPrice", alter: "السعر في السلة"))
                        .font(Font.custom("Beiruti-Regular", size: 10, relativeTo: .caption2))
                        .foregroundColor(AdminSurface.secondaryText.opacity(0.7))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(AdminSurface.control.opacity(0.6))
                )

                // Vector Flow & Delta Bubble
                VStack(spacing: 4) {
                    HStack(spacing: 3) {
                        Text(priceDiff > 0 ? "+\(formatCurrency(priceDiff))" : formatCurrency(priceDiff))
                            .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2))
                            .monospacedDigit()

                        if percentageChange > 0 {
                            Text(String(format: "(%.0f%%)", percentageChange))
                                .font(.system(size: 9, weight: .heavy))
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(primaryThemeColor.opacity(0.16))
                    )
                    .foregroundColor(primaryThemeColor)

                    Image(systemName: Language.isRTL() ? "arrow.left" : "arrow.right")
                        .font(.system(size: 15, weight: .black))
                        .foregroundColor(primaryThemeColor)
                }
                .frame(width: 86)

                // Authoritative Price (New / Official)
                VStack(spacing: 6) {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text(Language.get("POS_NewPriceBadge", alter: "معتمد سحابياً"))
                            .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2))
                    }
                    .foregroundColor(primaryThemeColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(primaryThemeColor.opacity(0.14), in: Capsule(style: .continuous))

                    Text(formatCurrency(discrepancy.authoritativePrice))
                        .font(Font.custom("Beiruti-Bold", size: 20, relativeTo: .title3))
                        .foregroundColor(primaryThemeColor)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Text(Language.get("POS_AuthoritativePrice", alter: "السعر الرسمي المعتمد"))
                        .font(Font.custom("Beiruti-Regular", size: 10, relativeTo: .caption2))
                        .foregroundColor(primaryThemeColor.opacity(0.85))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(primaryThemeColor.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(primaryThemeColor.opacity(0.32), lineWidth: 1.2)
                )
            }
            .padding(12)
        }
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(AdminSurface.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(primaryThemeColor.opacity(0.24), lineWidth: 1)
        )
    }

    private var cartImpactLedger: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.doc.horizontal")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(AdminSurface.secondaryText)

                Text(Language.get("POS_CartImpactTitle", alter: "أثر التحديث على إجمالي السلة"))
                    .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .subheadline))
                    .foregroundColor(AdminSurface.primaryText)

                Spacer()
            }

            Divider()
                .background(AdminSurface.hairline)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("POS_PerUnitDifference", alter: "للقطعة الواحدة"))
                        .font(Font.custom("Beiruti-Regular", size: 11, relativeTo: .caption))
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(priceDiff > 0 ? "+\(formatCurrency(priceDiff))" : formatCurrency(priceDiff))
                        .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .subheadline))
                        .foregroundColor(primaryThemeColor)
                        .monospacedDigit()
                }

                Spacer()

                if quantity > 1 {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Language.get("POS_LineTotalDifference", alter: "إجمالي فارق الصنف"))
                            .font(Font.custom("Beiruti-Regular", size: 11, relativeTo: .caption))
                            .foregroundColor(AdminSurface.secondaryText)
                        Text(lineDiff > 0 ? "+\(formatCurrency(lineDiff))" : formatCurrency(lineDiff))
                            .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .subheadline))
                            .foregroundColor(primaryThemeColor)
                            .monospacedDigit()
                    }
                }
            }

            if currentCartTotal > 0 {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Language.get("POS_CurrentCartTotal", alter: "الإجمالي الحالي"))
                            .font(Font.custom("Beiruti-Regular", size: 11, relativeTo: .caption))
                            .foregroundColor(AdminSurface.secondaryText)
                        Text(formatCurrency(currentCartTotal))
                            .font(Font.custom("Beiruti-Regular", size: 13, relativeTo: .subheadline))
                            .foregroundColor(AdminSurface.secondaryText)
                            .monospacedDigit()
                    }

                    Spacer()

                    Image(systemName: Language.isRTL() ? "arrow.left" : "arrow.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(AdminSurface.secondaryText.opacity(0.6))

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Language.get("POS_ProjectedCartTotal", alter: "الإجمالي بعد التحديث"))
                            .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption))
                            .foregroundColor(AdminSurface.primaryText)
                        Text(formatCurrency(projectedCartTotal))
                            .font(Font.custom("Beiruti-Bold", size: 15, relativeTo: .body))
                            .foregroundColor(AdminSurface.primaryText)
                            .monospacedDigit()
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(AdminSurface.control.opacity(0.5))
                )
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AdminSurface.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(AdminSurface.hairline, lineWidth: 1)
        )
    }

    private var bottomActionLaunchers: some View {
        VStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onApplyAuthoritativePrice()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 18, weight: .bold))

                    Text(Language.get("POS_UpdatePriceAndProceed", alter: "تحديث السعر في السلة والمتابعة"))
                        .font(Font.custom("Beiruti-Bold", size: 16, relativeTo: .body))

                    Spacer()

                    Text(formatCurrency(discrepancy.authoritativePrice * Double(quantity)))
                        .font(Font.custom("Beiruti-Bold", size: 14, relativeTo: .caption))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.2), in: Capsule(style: .continuous))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(
                    LinearGradient(
                        colors: [
                            Color(red: 0.05, green: 0.74, blue: 0.52),
                            Color(red: 0.02, green: 0.58, blue: 0.40)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.35), lineWidth: 1)
                )
                .shadow(color: Color(red: 0.05, green: 0.74, blue: 0.52).opacity(0.35), radius: 8, x: 0, y: 4)
            }
            .buttonStyle(POSReconcilePressStyle(scale: 0.98))

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onRemoveItem()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 14, weight: .semibold))

                    Text(Language.get("POS_RemoveItemFromCart", alter: "إزالة الصنف من السلة"))
                        .font(Font.custom("Beiruti-Bold", size: 14, relativeTo: .callout))
                }
                .foregroundColor(rosePrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(rosePrimary.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(rosePrimary.opacity(0.26), lineWidth: 1)
                )
            }
            .buttonStyle(POSReconcilePressStyle(scale: 0.98))

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onDismiss()
            } label: {
                Text(Language.get("POS_DismissInspection", alter: "إلغاء ومراجعة السلة"))
                    .font(Font.custom("Beiruti-Regular", size: 13, relativeTo: .caption))
                    .foregroundColor(AdminSurface.secondaryText)
                    .frame(height: 32)
            }
            .buttonStyle(.plain)
        }
    }
}


// MARK: - Customer Wholesale Request Inbox
// Firestore branch context comes from the shared staff-authorized BranchContextStore.
// Request reads and decisions remain behind the Infra callables; acceptance is not checkout.
private struct POSWholesaleRequestsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var branchContext = BranchContextStore.shared

    @State private var branches: [WholesaleBranch] = []
    @State private var branchID = ""
    @State private var requests: [WholesaleRequest] = []
    @State private var isLoadingBranches = false
    @State private var isLoadingRequests = false
    @State private var isReviewing = false
    @State private var branchError: String?
    @State private var branchWarning: String?
    @State private var requestError: String?
    @State private var reviewError: String?
    @State private var reviewSuccess: String?
    @State private var pendingDecision: ReviewDecision?
    @State private var failedDecision: ReviewDecision?
    @State private var searchText = ""
    @State private var selectedFilter: WholesaleFilter = .pending
    @State private var requestLoadGeneration = 0
    @State private var expandedRequestIDs: Set<String> = []

    private var rtl: Bool { Language.isRTL() }

    private struct WholesaleBranch: Identifiable {
        let id: String
        let nameAr: String
        let nameEn: String

        var name: String {
            let ar = nameAr.trimmingCharacters(in: .whitespacesAndNewlines)
            let en = nameEn.trimmingCharacters(in: .whitespacesAndNewlines)
            return Language.isRTL() ? (ar.isEmpty ? en : ar) : (en.isEmpty ? ar : en)
        }
    }

    private struct WholesaleLine {
        let productId: String
        let nameAr: String
        let nameEn: String
        let groupId: String
        let quantity: Int
        let unitsPerGroup: Int

        var name: String {
            let ar = nameAr.trimmingCharacters(in: .whitespacesAndNewlines)
            let en = nameEn.trimmingCharacters(in: .whitespacesAndNewlines)
            return Language.isRTL() ? (ar.isEmpty ? en : ar) : (en.isEmpty ? ar : en)
        }
    }

    private struct WholesaleRequest: Identifiable {
        let id: String
        let status: String
        let totalMinor: Int
        let currency: String
        let lines: [WholesaleLine]

        var shortCode: String { String(id.prefix(10)).uppercased() }
    }

    private struct ReviewDecision {
        let request: WholesaleRequest
        let branchID: String
        let action: String
    }

    private enum WholesaleFilter: String, CaseIterable, Identifiable {
        case pending
        case accepted
        case all
        var id: String { rawValue }
    }

    private enum ErrorContext: Equatable {
        case branches
        case requests
        case review
    }

    private var pendingCount: Int {
        requests.filter { $0.status == "pending_review" }.count
    }

    private var acceptedCount: Int {
        requests.filter { $0.status == "accepted_for_processing" }.count
    }

    private var selectedBranchName: String {
        branches.first(where: { $0.id == branchID })?.name
            ?? Language.get("POS_WholesaleSelectBranch", alter: "اختر الفرع")
    }

    private var visibleRequests: [WholesaleRequest] {
        let statusFiltered = requests.filter { request in
            switch selectedFilter {
            case .pending: return request.status == "pending_review"
            case .accepted: return request.status == "accepted_for_processing"
            case .all: return request.status == "pending_review" || request.status == "accepted_for_processing"
            }
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return statusFiltered }
        return statusFiltered.filter { request in
            request.id.localizedCaseInsensitiveContains(query)
                || request.shortCode.localizedCaseInsensitiveContains(query)
                || request.lines.contains { line in
                    line.name.localizedCaseInsensitiveContains(query)
                        || line.productId.localizedCaseInsensitiveContains(query)
                        || line.groupId.localizedCaseInsensitiveContains(query)
                }
        }
    }

    private func call(_ name: String, payload: [String: any Sendable] = [:]) async throws -> [String: Any] {
        let result = try await Functions.functions(region: "us-central1").httpsCallable(name).call(payload)
        return result.data as? [String: Any] ?? [:]
    }

    @MainActor
    private func loadBranches() async {
        guard !isLoadingBranches else { return }
        isLoadingBranches = true
        branchError = nil
        branchWarning = nil
        let previousBranchID = branchID

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            branchContext.reload { loadedBranches, error in
                let authorizedBranches = loadedBranches
                    .filter { $0.isActive }
                    .map { branch in
                        WholesaleBranch(
                            id: branch.branchID,
                            nameAr: branch.nameAr,
                            nameEn: branch.nameEn
                        )
                    }
                    .filter { !$0.id.isEmpty }

                self.branches = authorizedBranches

                if let error {
                    let nsError = error as NSError
                    POSLogger.warn(
                        "wholesale_branch_refresh_failed",
                        category: "firestore",
                        message: nsError.localizedDescription,
                        metadata: ["errorDomain": nsError.domain, "errorCode": nsError.code]
                    )
                    if authorizedBranches.isEmpty {
                        self.branchError = self.localizedError(error, context: .branches)
                    } else {
                        self.branchWarning = Language.get(
                            "POS_WholesaleBranchRefreshWarning",
                            alter: "تعذر تحديث قائمة الفروع. نعرض آخر قائمة فروع مصرح بها حتى يعود الاتصال."
                        )
                    }
                }

                if authorizedBranches.isEmpty {
                    self.branchID = ""
                    self.requests = []
                    if self.branchError == nil {
                        self.branchError = Language.get(
                            "POS_WholesaleNoBranchesMessage",
                            alter: "لا توجد فروع نشطة ومصرح لك بمراجعة طلبات الجملة فيها."
                        )
                    }
                } else {
                    let activeID = self.branchContext.activeBranch?.branchID
                    let defaultID = self.branchContext.systemDefaultBranch?.branchID
                    if authorizedBranches.contains(where: { $0.id == previousBranchID }) {
                        self.branchID = previousBranchID
                    } else if let activeID, authorizedBranches.contains(where: { $0.id == activeID }) {
                        self.branchID = activeID
                    } else if let defaultID, authorizedBranches.contains(where: { $0.id == defaultID }) {
                        self.branchID = defaultID
                    } else {
                        self.branchID = authorizedBranches[0].id
                    }
                }

                self.isLoadingBranches = false
                continuation.resume()
            }
        }

        // A changed branch triggers the single branch-change loader below.
        // If the branch stayed the same, explicitly refresh its request list.
        if !branchID.isEmpty && branchID == previousBranchID {
            await loadRequests(for: branchID)
        }
    }

    @MainActor
    private func loadRequests(for requestedBranchID: String) async {
        guard !requestedBranchID.isEmpty else { return }
        requestLoadGeneration += 1
        let generation = requestLoadGeneration
        isLoadingRequests = true
        requestError = nil

        do {
            let data = try await call("listWholesaleStaffRequests", payload: [
                "branchId": requestedBranchID,
                "statuses": ["pending_review", "accepted_for_processing"],
                "limit": 50
            ])
            guard generation == requestLoadGeneration, branchID == requestedBranchID else { return }

            let values = data["items"] as? [[String: Any]] ?? []
            requests = values.compactMap { item in
                guard let id = item["id"] as? String, !id.isEmpty else { return nil }
                let lines = (item["items"] as? [[String: Any]] ?? []).map { line in
                    WholesaleLine(
                        productId: line["productId"] as? String ?? "",
                        nameAr: line["nameAr"] as? String ?? "",
                        nameEn: line["nameEn"] as? String ?? "",
                        groupId: line["groupId"] as? String ?? "",
                        quantity: max(0, (line["groupQuantity"] as? NSNumber)?.intValue ?? 0),
                        unitsPerGroup: max(1, (line["unitsPerGroup"] as? NSNumber)?.intValue ?? 1)
                    )
                }
                return WholesaleRequest(
                    id: id,
                    status: item["status"] as? String ?? "pending_review",
                    totalMinor: max(0, (item["totalMinor"] as? NSNumber)?.intValue ?? 0),
                    currency: item["currency"] as? String ?? "QAR",
                    lines: lines
                )
            }
            reviewSuccess = nil
        } catch {
            guard generation == requestLoadGeneration, branchID == requestedBranchID else { return }
            let nsError = error as NSError
            POSLogger.warn(
                "wholesale_requests_load_failed",
                category: "firestore",
                message: nsError.localizedDescription,
                metadata: ["errorDomain": nsError.domain, "errorCode": nsError.code, "branchId": requestedBranchID]
            )
            requestError = localizedError(error, context: .requests)
        }

        if generation == requestLoadGeneration {
            isLoadingRequests = false
        }
    }

    @MainActor
    private func completeReview(_ review: ReviewDecision) async {
        guard !isReviewing else { return }
        isReviewing = true
        reviewError = nil
        reviewSuccess = nil
        failedDecision = nil
        defer { isReviewing = false }

        do {
            _ = try await call("reviewWholesaleStaffRequest", payload: [
                "branchId": review.branchID,
                "requestId": review.request.id,
                "decision": review.action,
                "note": ""
            ])
            if branchID == review.branchID {
                await loadRequests(for: review.branchID)
            }
            reviewSuccess = Language.get(
                "POS_WholesaleReviewSuccess",
                alter: "تم حفظ قرار مراجعة الطلب بنجاح."
            )
        } catch {
            let nsError = error as NSError
            POSLogger.warn(
                "wholesale_request_review_failed",
                category: "firestore",
                message: nsError.localizedDescription,
                metadata: ["errorDomain": nsError.domain, "errorCode": nsError.code, "branchId": review.branchID]
            )
            reviewError = localizedError(error, context: .review)
            failedDecision = review
        }
    }

    private func localizedError(_ error: Error, context: ErrorContext) -> String {
        let code = (error as NSError).code
        switch code {
        case 7:
            return Language.get("POS_WholesalePermissionDenied", alter: "لا تملك الصلاحية المطلوبة لهذا الفرع أو لمراجعة طلبات الجملة.")
        case 16:
            return Language.get("POS_WholesaleSessionExpired", alter: "انتهت جلسة الدخول. سجّل الدخول مرة أخرى ثم حاول.")
        case 14:
            return Language.get("POS_WholesaleNetworkUnavailable", alter: "تعذر الاتصال بالخدمة. تحقق من الإنترنت ثم حاول مرة أخرى.")
        case 5:
            return Language.get("POS_WholesaleServiceUnavailable", alter: "خدمة مراجعة طلبات الجملة غير متاحة حالياً. حاول مرة أخرى لاحقاً.")
        case 9 where context == .review:
            return Language.get("POS_WholesaleReviewStale", alter: "تم تغيير حالة الطلب بالفعل. حدّث القائمة قبل اتخاذ قرار آخر.")
        default:
            switch context {
            case .branches:
                return Language.get("POS_WholesaleBranchLoadFailed", alter: "تعذر تحميل الفروع. تحقق من الاتصال وصلاحياتك ثم حاول مرة أخرى.")
            case .requests:
                return Language.get("POS_WholesaleRequestsLoadFailed", alter: "تعذر تحميل طلبات الجملة لهذا الفرع. حاول تحديث القائمة.")
            case .review:
                return Language.get("POS_WholesaleReviewFailed", alter: "لم يتم حفظ القرار. حدّث الطلب وتحقق من صلاحياتك ثم حاول مرة أخرى.")
            }
        }
    }

    private func animate(_ updates: () -> Void) {
        if UIAccessibility.isReduceMotionEnabled {
            updates()
        } else {
            withAnimation(.easeOut(duration: 0.16), updates)
        }
    }

    private func filterTitle(_ filter: WholesaleFilter) -> String {
        switch filter {
        case .pending: return Language.get("POS_WholesalePending", alter: "قيد المراجعة")
        case .accepted: return Language.get("POS_WholesaleAccepted", alter: "مقبولة للمعالجة")
        case .all: return Language.get("POS_WholesaleAll", alter: "الكل")
        }
    }

    private func filterCount(_ filter: WholesaleFilter) -> Int {
        switch filter {
        case .pending: return pendingCount
        case .accepted: return acceptedCount
        case .all: return pendingCount + acceptedCount
        }
    }

    private func formattedTotal(_ request: WholesaleRequest) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = request.currency.isEmpty ? "QAR" : request.currency
        formatter.locale = Locale(identifier: rtl ? "ar" : "en")
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: Double(request.totalMinor) / 100.0))
            ?? String(format: "%.2f %@", Double(request.totalMinor) / 100.0, request.currency)
    }

    private var heroHeader: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                Text(Language.get("POS_WholesaleInboxEyebrow", alter: "إدارة المبيعات · الجملة"))
                    .font(AdminType.caption2Bold)
                    .tracking(0.7)
                    .foregroundStyle(AdminSurface.primary)
                Text(Language.get("POS_WholesaleInboxTitle", alter: "مراجعة طلبات الجملة"))
                    .font(AdminType.title2)
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Text(Language.get(
                    "POS_WholesaleInboxSubtitle",
                    alter: "راجع طلبات العملاء واتخذ قرار الفرع. القبول لا ينشئ عملية بيع أو يحجز المخزون."
                ))
                .font(AdminType.subheadline)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(AdminSurface.primary)
                .frame(width: 46, height: 46)
                .background(AdminSurface.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    private var branchPicker: some View {
        Menu {
            ForEach(branches) { branch in
                Button {
                    branchID = branch.id
                } label: {
                    if branch.id == branchID {
                        Label(branch.name, systemImage: "checkmark")
                    } else {
                        Text(branch.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "building.2.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(AdminSurface.primary)
                    .frame(width: 38, height: 38)
                    .background(AdminSurface.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(Language.get("POS_WholesaleBranchLabel", alter: "الفرع الحالي"))
                        .font(AdminType.caption2)
                        .foregroundStyle(AdminSurface.secondaryText)
                    Text(selectedBranchName)
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if isLoadingBranches {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(AdminSurface.secondaryText)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(AdminSurface.hairline, lineWidth: 0.8))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .disabled(branches.count < 2 || isLoadingBranches || isReviewing)
        .accessibilityLabel("\(Language.get("POS_WholesaleBranchLabel", alter: "الفرع الحالي")), \(selectedBranchName)")
        .accessibilityIdentifier("admin.pos.wholesale.branch")
    }

    private var summaryStrip: some View {
        HStack(spacing: 0) {
            summaryMetric(
                count: pendingCount,
                title: Language.get("POS_WholesalePending", alter: "قيد المراجعة"),
                tint: AdminSurface.amber
            )
            Rectangle()
                .fill(AdminSurface.hairline)
                .frame(width: 1, height: 34)
                .padding(.horizontal, 16)
            summaryMetric(
                count: acceptedCount,
                title: Language.get("POS_WholesaleAccepted", alter: "مقبولة للمعالجة"),
                tint: AdminSurface.emerald
            )
        }
        .padding(15)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(AdminSurface.hairline, lineWidth: 0.8))
        .accessibilityElement(children: .combine)
    }

    private func summaryMetric(count: Int, title: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Text(count.formatted())
                .font(.system(size: 23, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
            Text(title)
                .font(AdminType.caption1Bold)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ForEach(WholesaleFilter.allCases) { filter in
                let selected = selectedFilter == filter
                Button {
                    animate { selectedFilter = filter }
                } label: {
                    HStack(spacing: 6) {
                        Text(filterTitle(filter))
                        Text(filterCount(filter).formatted())
                            .font(.system(.caption2, design: .rounded, weight: .bold).monospacedDigit())
                            .opacity(selected ? 0.9 : 0.72)
                    }
                    .font(AdminType.caption1Bold)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .foregroundStyle(selected ? Color.white : AdminSurface.secondaryText)
                    .background(selected ? AdminSurface.primary : AdminSurface.control, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Language.get("POS_WholesaleFilterLabel", alter: "تصفية الطلبات"))
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(AdminSurface.secondaryText)
            TextField(
                Language.get("POS_WholesaleSearchPlaceholder", alter: "ابحث برقم الطلب أو اسم الصنف"),
                text: $searchText
            )
            .font(AdminType.body)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .accessibilityLabel(Language.get("POS_WholesaleSearchPlaceholder", alter: "ابحث برقم الطلب أو اسم الصنف"))
            .accessibilityIdentifier("admin.pos.wholesale.search")

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Language.get("Clear", alter: "مسح البحث"))
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(AdminSurface.hairline, lineWidth: 0.8))
    }

    private func statusBadge(for request: WholesaleRequest) -> some View {
        let pending = request.status == "pending_review"
        let tint = pending ? AdminSurface.amber : AdminSurface.emerald
        let title = pending
            ? Language.get("POS_WholesalePending", alter: "قيد المراجعة")
            : Language.get("POS_WholesaleAccepted", alter: "مقبولة للمعالجة")
        return HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(title).font(AdminType.caption2Bold)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(0.11), in: Capsule())
        .accessibilityLabel(title)
    }

    private func requestCard(_ request: WholesaleRequest) -> some View {
        let expanded = expandedRequestIDs.contains(request.id)
        let visibleLines = expanded ? request.lines : Array(request.lines.prefix(2))

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("#\(request.shortCode)")
                        .font(AdminType.headlineBold)
                        .foregroundStyle(AdminSurface.primaryText)
                    Text("\(Language.get("POS_WholesaleLineCount", alter: "عدد البنود")) · \(request.lines.count)")
                        .font(AdminType.caption1)
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                Spacer(minLength: 6)
                statusBadge(for: request)
            }

            Divider().overlay(AdminSurface.hairline)

            if request.lines.isEmpty {
                Label(
                    Language.get("POS_WholesaleNoItems", alter: "لا توجد تفاصيل أصناف لهذا الطلب"),
                    systemImage: "exclamationmark.circle"
                )
                .font(AdminType.footnote)
                .foregroundStyle(AdminSurface.secondaryText)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(visibleLines.enumerated()), id: \.offset) { index, line in
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(line.name.isEmpty ? line.productId : line.name)
                                    .font(AdminType.subheadlineBold)
                                    .foregroundStyle(AdminSurface.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                                if !line.groupId.isEmpty {
                                    Text(line.groupId)
                                        .font(AdminType.caption2)
                                        .foregroundStyle(AdminSurface.secondaryText)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            Text("\(line.quantity) × \(line.unitsPerGroup)")
                                .font(.system(.caption, design: .monospaced, weight: .semibold))
                                .foregroundStyle(AdminSurface.secondaryText)
                                .fixedSize()
                        }
                        .padding(.vertical, 9)
                        if index < visibleLines.count - 1 {
                            Divider().overlay(AdminSurface.hairline.opacity(0.75))
                        }
                    }
                }

                if request.lines.count > 2 {
                    Button {
                        animate {
                            if expanded {
                                expandedRequestIDs.remove(request.id)
                            } else {
                                expandedRequestIDs.insert(request.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(expanded
                                 ? Language.get("POS_WholesaleShowLess", alter: "عرض أقل")
                                 : String(format: Language.get("POS_WholesaleShowMoreFormat", alter: "عرض %d بنود إضافية"), request.lines.count - 2))
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .font(AdminType.caption1Bold)
                        .foregroundStyle(AdminSurface.primary)
                        .frame(minHeight: 36, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Language.get("POS_WholesaleTotal", alter: "إجمالي الطلب"))
                        .font(AdminType.caption2)
                        .foregroundStyle(AdminSurface.secondaryText)
                    Text(formattedTotal(request))
                        .font(AdminType.title3Bold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .monospacedDigit()
                }
                Spacer(minLength: 6)
                if request.status == "pending_review" {
                    HStack(spacing: 8) {
                        Button {
                            pendingDecision = ReviewDecision(request: request, branchID: branchID, action: "reject")
                        } label: {
                            Label(Language.get("POS_WholesaleReject", alter: "رفض"), systemImage: "xmark")
                                .font(AdminType.caption1Bold)
                                .foregroundStyle(AdminSurface.danger)
                                .frame(minWidth: 78, minHeight: 46)
                                .padding(.horizontal, 7)
                                .background(AdminSurface.danger.opacity(0.09), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isReviewing || branchID.isEmpty)
                        .accessibilityIdentifier("admin.pos.wholesale.reject.\(request.id)")

                        Button {
                            pendingDecision = ReviewDecision(request: request, branchID: branchID, action: "accept")
                        } label: {
                            Label(Language.get("POS_WholesaleAccept", alter: "قبول للمعالجة"), systemImage: "checkmark")
                                .font(AdminType.caption1Bold)
                                .foregroundStyle(Color.white)
                                .frame(minWidth: 104, minHeight: 46)
                                .padding(.horizontal, 8)
                                .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isReviewing || branchID.isEmpty)
                        .accessibilityIdentifier("admin.pos.wholesale.accept.\(request.id)")
                    }
                } else {
                    Label(
                        Language.get("POS_WholesaleAwaitingCheckout", alter: "بانتظار استكمال البيع من نقطة البيع"),
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(AdminSurface.emerald)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(AdminSurface.hairline, lineWidth: 0.85))
        .accessibilityElement(children: .contain)
    }

    private func noticePanel(
        title: String,
        message: String,
        symbol: String,
        tint: Color,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(AdminType.subheadlineBold)
                .foregroundStyle(tint)
            Text(message)
                .font(AdminType.subheadline)
                .foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(AdminType.caption1Bold)
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .buttonStyle(.plain)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tint.opacity(0.25), lineWidth: 1))
    }

    private var emptyState: some View {
        VStack(spacing: 11) {
            Image(systemName: searchText.isEmpty ? "tray" : "magnifyingglass")
                .font(.system(size: 25, weight: .regular))
                .foregroundStyle(AdminSurface.secondaryText)
                .frame(width: 54, height: 54)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            Text(searchText.isEmpty
                 ? Language.get("POS_WholesaleNoRequestsTitle", alter: "لا توجد طلبات في هذا القسم")
                 : Language.get("POS_WholesaleNoMatchesTitle", alter: "لا توجد نتائج مطابقة"))
                .font(AdminType.headlineBold)
                .foregroundStyle(AdminSurface.primaryText)
            Text(searchText.isEmpty
                 ? Language.get("POS_WholesaleNoRequestsMessage", alter: "ستظهر طلبات العملاء الجديدة هنا عند إرسالها.")
                 : Language.get("POS_WholesaleNoMatchesMessage", alter: "جرّب البحث برقم الطلب أو اسم صنف مختلف."))
                .font(AdminType.subheadline)
                .foregroundStyle(AdminSurface.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !searchText.isEmpty {
                Button(Language.get("POS_WholesaleClearSearch", alter: "مسح البحث")) {
                    searchText = ""
                }
                .font(AdminType.caption1Bold)
                .foregroundStyle(AdminSurface.primary)
                .buttonStyle(.plain)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 22)
        .padding(.vertical, 34)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(AdminSurface.hairline, lineWidth: 0.8))
        .accessibilityElement(children: .combine)
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .tint(AdminSurface.primary)
            Text(Language.get("POS_WholesaleLoadingRequests", alter: "جارٍ تحميل طلبات هذا الفرع…"))
                .font(AdminType.subheadline)
                .foregroundStyle(AdminSurface.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 42)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Language.get("POS_WholesaleLoadingRequests", alter: "جارٍ تحميل طلبات هذا الفرع…"))
    }

    private var branchLoadingState: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small).tint(AdminSurface.primary)
            Text(Language.get("POS_WholesaleLoadingBranches", alter: "جارٍ تحميل الفروع المصرح بها…"))
                .font(AdminType.subheadline)
                .foregroundStyle(AdminSurface.secondaryText)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    heroHeader

                    if !branches.isEmpty {
                        branchPicker
                    } else if isLoadingBranches {
                        branchLoadingState
                    }

                    if let branchError {
                        noticePanel(
                            title: Language.get("POS_WholesaleBranchLoadFailedTitle", alter: "تعذر تحميل الفروع"),
                            message: branchError,
                            symbol: "wifi.exclamationmark",
                            tint: AdminSurface.danger,
                            actionTitle: Language.get("POS_WholesaleRetry", alter: "إعادة المحاولة"),
                            action: { Task { await loadBranches() } }
                        )
                    } else if !branchID.isEmpty {
                        if let branchWarning {
                            noticePanel(
                                title: Language.get("POS_WholesaleBranchRefreshWarningTitle", alter: "قائمة الفروع غير محدثة"),
                                message: branchWarning,
                                symbol: "arrow.clockwise.circle",
                                tint: AdminSurface.amber,
                                actionTitle: Language.get("POS_WholesaleRetry", alter: "تحديث"),
                                action: { Task { await loadBranches() } }
                            )
                        }

                        summaryStrip
                        filterBar
                        searchField

                        if let reviewError {
                            noticePanel(
                                title: Language.get("POS_WholesaleReviewFailedTitle", alter: "تعذر حفظ القرار"),
                                message: reviewError,
                                symbol: "exclamationmark.triangle",
                                tint: AdminSurface.danger,
                                actionTitle: failedDecision == nil ? nil : Language.get("POS_WholesaleRetryDecision", alter: "إعادة محاولة القرار"),
                                action: {
                                    if let failedDecision {
                                        pendingDecision = failedDecision
                                        self.reviewError = nil
                                    }
                                }
                            )
                        }

                        if let reviewSuccess {
                            Label(reviewSuccess, systemImage: "checkmark.circle.fill")
                                .font(AdminType.subheadlineBold)
                                .foregroundStyle(AdminSurface.emerald)
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(AdminSurface.emerald.opacity(0.09), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        }

                        if let requestError, !requests.isEmpty {
                            noticePanel(
                                title: Language.get("POS_WholesaleRequestsRefreshFailedTitle", alter: "تعذر تحديث الطلبات"),
                                message: requestError,
                                symbol: "arrow.clockwise.circle",
                                tint: AdminSurface.amber,
                                actionTitle: Language.get("POS_WholesaleRetry", alter: "إعادة المحاولة"),
                                action: { Task { await loadRequests(for: branchID) } }
                            )
                        }

                        if isLoadingRequests && requests.isEmpty {
                            loadingState
                        } else if let requestError, requests.isEmpty {
                            noticePanel(
                                title: Language.get("POS_WholesaleRequestsLoadFailedTitle", alter: "تعذر تحميل الطلبات"),
                                message: requestError,
                                symbol: "wifi.exclamationmark",
                                tint: AdminSurface.danger,
                                actionTitle: Language.get("POS_WholesaleRetry", alter: "إعادة المحاولة"),
                                action: { Task { await loadRequests(for: branchID) } }
                            )
                        } else if visibleRequests.isEmpty {
                            emptyState
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(visibleRequests) { request in
                                    requestCard(request)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 30)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .background(AdminSurface.background.ignoresSafeArea())
            .refreshable { await loadBranches() }
            .navigationTitle(Language.get("POS_WholesaleInboxTitle", alter: "مراجعة طلبات الجملة"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Text(Language.get("Close", alter: "إغلاق"))
                    }
                    .accessibilityLabel(Language.get("Close", alter: "إغلاق"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await loadBranches() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoadingBranches || isLoadingRequests || isReviewing)
                    .accessibilityLabel(Language.get("POS_WholesaleRefresh", alter: "تحديث طلبات الجملة"))
                }
            }
            .task { await loadBranches() }
            .onChange(of: branchID) { newValue in
                requests = []
                requestError = nil
                reviewSuccess = nil
                expandedRequestIDs.removeAll()
                guard !newValue.isEmpty else {
                    isLoadingRequests = false
                    return
                }
                Task { await loadRequests(for: newValue) }
            }
            .confirmationDialog(
                Language.get("POS_WholesaleDecisionConfirmTitle", alter: "تأكيد قرار مراجعة الطلب"),
                isPresented: Binding(
                    get: { pendingDecision != nil },
                    set: { if !$0 { pendingDecision = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let review = pendingDecision {
                    Button(
                        review.action == "reject"
                            ? Language.get("POS_WholesaleReject", alter: "رفض الطلب")
                            : Language.get("POS_WholesaleAccept", alter: "قبول للمعالجة"),
                        role: review.action == "reject" ? .destructive : nil
                    ) {
                        pendingDecision = nil
                        Task { await completeReview(review) }
                    }
                }
                Button(Language.get("Cancel", alter: "إلغاء"), role: .cancel) {
                    pendingDecision = nil
                }
            } message: {
                Text(Language.get(
                    "POS_WholesaleDecisionConfirmMessage",
                    alter: "هذا القرار يحدّث حالة الطلب فقط. لن يتم إنشاء إيصال بيع أو تحصيل دفعة أو حجز مخزون."
                ))
            }
        }
    }
}
