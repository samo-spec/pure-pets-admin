//
//  PPBranchEditorView.swift
//  PurePetsAdmin
//
//  AXIOM OMEGA 1.3.0 (AXO) × FIRECORE — Branch Metadata Dossier Studio.
//  Architecture (M5 — Operational Readiness Command Ledger + Spatial Dossier):
//  - Single-writer FIRECORE callable (`adminBranchCommand`) with optimistic concurrency
//    (`expectedRevision`), atomic mutual exclusion, explicit field clearing, and durable audit.
//  - Honest 5-pillar weighted metadata readiness (Identity, Spatial Pickup, Contact, Operations, Compliance).
//  - Conditional courier pickup verification (never shows verified badge without valid finite coords).
//  - Qatar National Address (Blue Plate: City / Zone / Street / Building) + MapKit pickup picker.
//  - Live searchable Branch Manager picker (`adminBranchCommand` action: `list_managers`).
//  - 7-capability operational matrix (POS, Pickup, Delivery Dispatch, Quarantine, Hotel, Grooming, Vet).
//  - Full dirty-state discard protection, revision-conflict reload, and consumer stock sync retry.
//  - Dedicated iPhone (thumb deck) and iPad (dual-wing dossier console), 100% Beiruti typography,
//    AX1–AX5 Dynamic Type adaptation, bidi isolation, VoiceOver semantics, and Reduce Motion safety.
//

import SwiftUI
import MapKit
import CoreLocation
@preconcurrency import FirebaseFirestore
import FirebaseAuth
@preconcurrency import FirebaseFunctions
import UIKit

// MARK: - Shared Formatting & Bidi Utilities

enum PPBranchFormatters {
    @MainActor private static var arabicFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ar_QA")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    @MainActor private static var englishFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_QA")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    @MainActor static func mediumDateTime(_ date: Date?) -> String {
        guard let date else { return "—" }
        return Language.isRTL() ? arabicFormatter.string(from: date) : englishFormatter.string(from: date)
    }

    static func bidiIsolated(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return "\u{2066}\(trimmed)\u{2069}"
    }

    static func dialablePhone(_ raw: String) -> String? {
        let map: [Character: Character] = [
            "٠": "0", "١": "1", "٢": "2", "٣": "3", "٤": "4",
            "٥": "5", "٦": "6", "٧": "7", "٨": "8", "٩": "9",
            "۰": "0", "۱": "1", "۲": "2", "۳": "3", "۴": "4",
            "۵": "5", "۶": "6", "۷": "7", "۸": "8", "۹": "9"
        ]
        var out = ""
        for ch in raw {
            let mapped = map[ch] ?? ch
            if mapped.isASCII && (mapped.isNumber || (mapped == "+" && out.isEmpty)) {
                out.append(mapped)
            }
        }
        return out.count >= 6 ? out : nil
    }

    static func whatsAppDigits(_ raw: String) -> String? {
        guard let dial = dialablePhone(raw) else { return nil }
        let digits = dial.filter(\.isNumber)
        if digits.count == 8 { return "974\(digits)" }
        return digits.count >= 8 ? digits : nil
    }

    static func isValidEmail(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let parts = trimmed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains(".") else { return false }
        let domainParts = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return domainParts.allSatisfy { !$0.isEmpty } && (domainParts.last?.count ?? 0) >= 2
    }
}

// MARK: - Supporting Models

struct BranchManagerOption: Identifiable, Hashable, Sendable {
    let uid: String
    let displayName: String
    let role: String
    let email: String

    var id: String { uid }
}

enum BranchCapabilityDescriptor: String, CaseIterable, Identifiable {
    case pos = "pos"
    case pickup = "pickup"
    case deliveryDispatch = "deliveryDispatch"
    case livePetQuarantine = "livePetQuarantine"
    case hotel = "hotel"
    case grooming = "grooming"
    case vet = "vet"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pos: return Language.get("Branches_Cap_POS", alter: "نقطة البيع (POS)")
        case .pickup: return Language.get("Branches_Cap_Pickup", alter: "استلام الشحنات")
        case .deliveryDispatch: return Language.get("Branches_Cap_DeliveryDispatch", alter: "توجيه التوصيل")
        case .livePetQuarantine: return Language.get("Branches_Cap_Quarantine", alter: "حجر الحيوانات الحية")
        case .hotel: return Language.get("Branches_Cap_Hotel", alter: "فندق الحيوانات")
        case .grooming: return Language.get("Branches_Cap_Grooming", alter: "العناية والتجميل")
        case .vet: return Language.get("Branches_Cap_Vet", alter: "العيادة البيطرية")
        }
    }

    var symbol: String {
        switch self {
        case .pos: return "creditcard.fill"
        case .pickup: return "shippingbox.fill"
        case .deliveryDispatch: return "box.truck.fill"
        case .livePetQuarantine: return "cross.case.fill"
        case .hotel: return "bed.double.fill"
        case .grooming: return "scissors"
        case .vet: return "stethoscope"
        }
    }
}

struct BranchReadinessPillar: Identifiable {
    let id: String
    let title: String
    let ratio: Double
    let isComplete: Bool
}

// MARK: - Root Adaptive Coordinator

@MainActor
public struct PPBranchEditorView: View {
    let branch: PPBranchModel?
    let canManage: Bool
    let agentCount: Int
    let onDismiss: @MainActor @Sendable () -> Void
    let onSaved: @MainActor @Sendable (String) -> Void
    let onDelete: (@MainActor @Sendable (PPBranchModel) -> Void)?

    @StateObject private var state: BranchEditorState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    public init(
        branch: PPBranchModel?,
        canManage: Bool,
        agentCount: Int = 0,
        onDismiss: @escaping @MainActor @Sendable () -> Void,
        onSaved: @escaping @MainActor @Sendable (String) -> Void,
        onDelete: (@MainActor @Sendable (PPBranchModel) -> Void)? = nil
    ) {
        self.branch = branch
        self.canManage = canManage
        self.agentCount = agentCount
        self.onDismiss = onDismiss
        self.onSaved = onSaved
        self.onDelete = onDelete
        _state = StateObject(wrappedValue: BranchEditorState(
            branch: branch,
            agentCount: agentCount,
            canManage: canManage,
            onSaved: onSaved
        ))
    }

    private var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
    }

    public var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            if isPad {
                PPBranchEditorPadView(
                    state: state,
                    onDismiss: handleDismissRequest,
                    onSave: { state.saveBranch() },
                    onDelete: {
                        if let b = state.currentModelForArchive ?? branch {
                            onDelete?(b)
                        }
                    }
                )
            } else {
                PPBranchEditorPhoneView(
                    state: state,
                    onDismiss: handleDismissRequest,
                    onSave: { state.saveBranch() },
                    onDelete: {
                        if let b = state.currentModelForArchive ?? branch {
                            onDelete?(b)
                        }
                    }
                )
            }

            if let toast = state.toastMessage {
                VStack {
                    Spacer()
                    BranchToastBanner(message: toast, isError: state.isErrorToast)
                        .padding(.horizontal, AdminSpacing.screenMargin)
                        .padding(.bottom, isPad ? 36 : 96)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .animation(AdminAnimation.standard, value: state.toastMessage)
                .zIndex(100)
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .sheet(isPresented: $state.isPickingLocation) {
            PPBranchLocationPicker(
                branchName: state.effectiveDisplayName,
                initialCoordinate: state.coordinate2D,
                initialAddress: state.address,
                onConfirm: { coordinate, address in
                    state.applySelectedLocation(coordinate: coordinate, address: address)
                    state.isPickingLocation = false
                },
                onDismiss: {
                    state.isPickingLocation = false
                }
            )
        }
        .sheet(isPresented: $state.isPickingManager) {
            BranchManagerPickerSheet(state: state)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .confirmationDialog(
            Language.get("Branches_UnsavedChanges_Title", alter: "تغييرات غير محفوظة"),
            isPresented: $state.showDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button(Language.get("Branches_DiscardChanges", alter: "تجاهل التغييرات"), role: .destructive) {
                onDismiss()
            }
            Button(Language.get("Branches_KeepEditing", alter: "متابعة التعديل"), role: .cancel) {}
        } message: {
            Text(Language.get("Branches_UnsavedChanges_Message", alter: "هل تريد تجاهل التعديلات التي أجريتها على بيانات هذا الفرع؟"))
        }
    }

    private func handleDismissRequest() {
        if state.hasUnsavedChanges && !state.isSaving {
            state.showDiscardConfirmation = true
        } else {
            onDismiss()
        }
    }
}

// MARK: - Backward-Compatible Alias for BranchesView

@MainActor
public struct AdminBranchEditorSheet: View {
    let branch: PPBranchModel?
    let canManage: Bool
    let agentCount: Int
    let onDismiss: @MainActor @Sendable () -> Void
    let onSaved: @MainActor @Sendable (String) -> Void
    let onDelete: (@MainActor @Sendable (PPBranchModel) -> Void)?

    public init(
        branch: PPBranchModel?,
        canManage: Bool,
        agentCount: Int = 0,
        onDismiss: @escaping @MainActor @Sendable () -> Void,
        onSaved: @escaping @MainActor @Sendable (String) -> Void,
        onDelete: (@MainActor @Sendable (PPBranchModel) -> Void)? = nil
    ) {
        self.branch = branch
        self.canManage = canManage
        self.agentCount = agentCount
        self.onDismiss = onDismiss
        self.onSaved = onSaved
        self.onDelete = onDelete
    }

    public var body: some View {
        PPBranchEditorView(
            branch: branch,
            canManage: canManage,
            agentCount: agentCount,
            onDismiss: onDismiss,
            onSaved: onSaved,
            onDelete: onDelete
        )
    }
}

// MARK: - State Management Machine (FIRECORE Single-Writer Bound)

@MainActor
final class BranchEditorState: ObservableObject {
    @Published private(set) var originalBranch: PPBranchModel?
    let agentCount: Int
    let canManage: Bool
    @Published private(set) var isEditing: Bool
    @Published private(set) var persistedBranchID: String?
    @Published private(set) var currentRevision: Int
    let onSaved: (@MainActor @Sendable (String) -> Void)?

    // Identity
    @Published var nameAr: String
    @Published var nameEn: String
    @Published var code: String

    // Address & Qatar Blue Plate
    @Published var address: String
    @Published var city: String
    @Published var zoneNumber: String
    @Published var streetNumber: String
    @Published var buildingNumber: String

    // Contact Channels
    @Published var phone: String
    @Published var whatsapp: String
    @Published var email: String

    // Spatial Telemetry & Courier Pickup Point
    @Published var latitude: Double?
    @Published var longitude: Double?
    @Published var locationPoints: String?
    @Published var didExplicitlyClearCoordinates: Bool = false
    @Published var isPickingLocation: Bool = false

    // Operational Topology & Capabilities
    @Published var stockMode: PPBranchStockMode
    @Published var isActive: Bool
    @Published var isDefault: Bool
    @Published var isConsumerAppStock: Bool
    @Published var capabilities: [String: Bool]

    // Enterprise Compliance & Manager
    @Published var operatingHours: String
    @Published var taxNumber: String
    @Published var crNumber: String
    @Published var managerId: String
    @Published var managerName: String

    // Manager Directory Sheet State
    @Published var isPickingManager: Bool = false
    @Published var isLoadingManagers: Bool = false
    @Published var managerOptions: [BranchManagerOption] = []
    @Published var managerLoadError: String? = nil

    // Interaction, Recovery & Telemetry States
    @Published var isSaving: Bool = false
    @Published var isReloadingConflict: Bool = false
    @Published var isRetryingSync: Bool = false
    @Published var validationError: String? = nil
    @Published var hasRevisionConflict: Bool = false
    @Published var syncFailureMessage: String? = nil
    @Published var toastMessage: String? = nil
    @Published var isErrorToast: Bool = false
    @Published var showEnterpriseFields: Bool = false
    @Published var showDiscardConfirmation: Bool = false

    private var initialFingerprint: String = ""

    init(
        branch: PPBranchModel?,
        agentCount: Int,
        canManage: Bool,
        onSaved: (@MainActor @Sendable (String) -> Void)? = nil
    ) {
        self.originalBranch = branch
        self.agentCount = agentCount
        self.canManage = canManage
        self.isEditing = branch != nil
        self.persistedBranchID = branch?.branchID.isEmpty == false ? branch?.branchID : nil
        self.currentRevision = branch?.revision ?? 0
        self.onSaved = onSaved

        _nameAr = Published(initialValue: branch?.nameAr ?? "")
        _nameEn = Published(initialValue: branch?.nameEn ?? "")
        _code = Published(initialValue: branch?.code ?? "")

        _address = Published(initialValue: branch?.address ?? "")
        _city = Published(initialValue: branch?.city ?? "")
        _zoneNumber = Published(initialValue: branch?.zoneNumber ?? "")
        _streetNumber = Published(initialValue: branch?.streetNumber ?? "")
        _buildingNumber = Published(initialValue: branch?.buildingNumber ?? "")

        _phone = Published(initialValue: branch?.phone ?? "")
        _whatsapp = Published(initialValue: branch?.whatsapp ?? "")
        _email = Published(initialValue: branch?.email ?? "")

        if let b = branch, b.hasCoordinates, PPBranchModel.isValidLatitude(b.latitude, longitude: b.longitude) {
            _latitude = Published(initialValue: b.latitude)
            _longitude = Published(initialValue: b.longitude)
            _locationPoints = Published(initialValue: b.locationPoints ?? String(format: "%.6f,%.6f", b.latitude, b.longitude))
        } else {
            _latitude = Published(initialValue: nil)
            _longitude = Published(initialValue: nil)
            _locationPoints = Published(initialValue: nil)
        }

        _stockMode = Published(initialValue: branch?.stockMode ?? .perAgent)
        _isActive = Published(initialValue: branch?.isActive ?? true)
        _isDefault = Published(initialValue: branch?.isDefault ?? false)
        _isConsumerAppStock = Published(initialValue: branch?.isConsumerAppStock ?? false)

        var initCaps: [String: Bool] = [
            PPBranchCapabilityPOS: true,
            PPBranchCapabilityPickup: true,
            PPBranchCapabilityDeliveryDispatch: true,
            PPBranchCapabilityLivePetQuarantine: false,
            PPBranchCapabilityHotel: false,
            PPBranchCapabilityGrooming: false,
            PPBranchCapabilityVet: false
        ]
        if let b = branch {
            for cap in BranchCapabilityDescriptor.allCases {
                initCaps[cap.rawValue] = b.hasCapability(cap.rawValue)
            }
        }
        _capabilities = Published(initialValue: initCaps)

        let initHours = branch?.operatingHours?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let initTax = branch?.taxNumber?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let initCr = branch?.crNumber?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let initMgrId = branch?.managerId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let initMgrName = branch?.managerName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        _operatingHours = Published(initialValue: initHours)
        _taxNumber = Published(initialValue: initTax)
        _crNumber = Published(initialValue: initCr)
        _managerId = Published(initialValue: initMgrId)
        _managerName = Published(initialValue: initMgrName)

        let hasAnyEnterpriseValue = !initHours.isEmpty || !initTax.isEmpty || !initCr.isEmpty || !initMgrId.isEmpty
        _showEnterpriseFields = Published(initialValue: hasAnyEnterpriseValue)

        self.initialFingerprint = computeFingerprint()
    }

    var currentModelForArchive: PPBranchModel? {
        originalBranch
    }

    private func computeFingerprint() -> String {
        let capStr = BranchCapabilityDescriptor.allCases
            .map { "\($0.rawValue)=\(capabilities[$0.rawValue] ?? false)" }
            .joined(separator: ",")
        let latStr = latitude.map { String(format: "%.6f", $0) } ?? ""
        let lngStr = longitude.map { String(format: "%.6f", $0) } ?? ""
        return [
            nameAr, nameEn, code, address, city, zoneNumber, streetNumber, buildingNumber,
            phone, whatsapp, email, latStr, lngStr,
            "\(stockMode.rawValue)", "\(isActive)", "\(isDefault)", "\(isConsumerAppStock)",
            capStr, operatingHours, taxNumber, crNumber, managerId
        ].joined(separator: "|")
    }

    var hasUnsavedChanges: Bool {
        computeFingerprint() != initialFingerprint
    }

    var hasCoordinates: Bool {
        guard let lat = latitude, let lng = longitude else { return false }
        return PPBranchModel.isValidLatitude(lat, longitude: lng)
    }

    var coordinate2D: CLLocationCoordinate2D? {
        guard let lat = latitude, let lng = longitude, hasCoordinates else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    // 5-Pillar Weighted Metadata Readiness (matches PPBranchModel.metadataReadinessScore)
    var readinessPillars: [BranchReadinessPillar] {
        let arOk = !nameAr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let enOk = !nameEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let codeOk = !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let idRatio: Double = ((arOk && enOk) ? 0.70 : ((arOk || enOk) ? 0.40 : 0.0)) + (codeOk ? 0.30 : 0.0)

        let addrOk = !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let spatialRatio: Double = (hasCoordinates ? 0.68 : 0.0) + (addrOk ? 0.32 : 0.0)

        let phoneOk = !phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let secContactOk = !whatsapp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let contactRatio: Double = (phoneOk ? 0.73 : 0.0) + (secContactOk ? 0.27 : 0.0)

        let hoursOk = !operatingHours.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let mgrOk = !managerId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let opsRatio: Double = (hoursOk ? 0.53 : 0.0) + (mgrOk ? 0.47 : 0.0)

        let crOk = !crNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let taxOk = !taxNumber.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let complianceRatio: Double = (crOk ? 0.52 : 0.0) + (taxOk ? 0.48 : 0.0)

        return [
            BranchReadinessPillar(id: "identity", title: Language.get("Branches_Readiness_Pillar_Identity", alter: "الهوية"), ratio: idRatio, isComplete: idRatio >= 0.99),
            BranchReadinessPillar(id: "spatial", title: Language.get("Branches_Readiness_Pillar_Spatial", alter: "الموقع والاستلام"), ratio: spatialRatio, isComplete: spatialRatio >= 0.99),
            BranchReadinessPillar(id: "contact", title: Language.get("Branches_Readiness_Pillar_Contact", alter: "التواصل"), ratio: contactRatio, isComplete: contactRatio >= 0.99),
            BranchReadinessPillar(id: "operations", title: Language.get("Branches_Readiness_Pillar_Operations", alter: "التشغيل"), ratio: opsRatio, isComplete: opsRatio >= 0.99),
            BranchReadinessPillar(id: "compliance", title: Language.get("Branches_Readiness_Pillar_Compliance", alter: "الامتثال"), ratio: complianceRatio, isComplete: complianceRatio >= 0.99),
        ]
    }

    var completionRatio: Double {
        let weights: [Double] = [0.20, 0.25, 0.15, 0.15, 0.25]
        let pillars = readinessPillars
        let total = zip(pillars, weights).reduce(0.0) { $0 + ($1.0.ratio * $1.1) }
        return min(1.0, max(0.0, total))
    }

    var completionPercentageText: String {
        "\(Int((completionRatio * 100.0).rounded()))%"
    }

    var effectiveDisplayName: String {
        let ar = nameAr.trimmingCharacters(in: .whitespacesAndNewlines)
        let en = nameEn.trimmingCharacters(in: .whitespacesAndNewlines)
        if Language.isRTL() {
            return !ar.isEmpty ? ar : (!en.isEmpty ? en : Language.get("Branches_New", alter: "فرع جديد"))
        } else {
            return !en.isEmpty ? en : (!ar.isEmpty ? ar : Language.get("Branches_New", alter: "New Branch"))
        }
    }

    var effectiveSubtitle: String {
        let c = code.trimmingCharacters(in: .whitespacesAndNewlines)
        return !c.isEmpty ? PPBranchFormatters.bidiIsolated(c) : Language.get("Branches_Info", alter: "المعلومات")
    }

    var canDelete: Bool {
        guard isEditing, canManage else { return false }
        if isDefault || isConsumerAppStock { return false }
        if agentCount > 0 { return false }
        return true
    }

    var archiveBlockerMessage: String? {
        if isDefault {
            return Language.get("Branches_Cannot_Archive_Default", alter: "لا يمكن أرشفة الفرع الرئيسي الافتراضي قبل تعيين فرع رئيسي آخر.")
        }
        if isConsumerAppStock {
            return Language.get("Branches_Cannot_Archive_ConsumerStock", alter: "لا يمكن أرشفة فرع مخزون تطبيق العملاء قبل تعيين فرع آخر.")
        }
        if agentCount > 0 {
            return String(format: Language.get("Branches_Cannot_Deactivate_Agents", alter: "لا يمكن التعطيل: يوجد %ld وكيل(وكلاء) نشط مرتبط."), agentCount)
        }
        return nil
    }

    var displayedManagerLabel: String {
        let cleanName = managerName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty { return cleanName }
        let cleanId = managerId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanId.isEmpty { return PPBranchFormatters.bidiIsolated(cleanId) }
        return Language.get("Branches_Manager_None", alter: "لم يُعيَّن مدير بعد")
    }

    func capabilityBinding(for descriptor: BranchCapabilityDescriptor) -> Binding<Bool> {
        Binding(
            get: { self.capabilities[descriptor.rawValue] ?? false },
            set: { newValue in
                self.capabilities[descriptor.rawValue] = newValue
            }
        )
    }

    func applySelectedLocation(coordinate: CLLocationCoordinate2D, address: String) {
        guard PPBranchModel.isValidLatitude(coordinate.latitude, longitude: coordinate.longitude) else { return }
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
        self.locationPoints = String(format: "%.6f,%.6f", coordinate.latitude, coordinate.longitude)
        self.didExplicitlyClearCoordinates = false
        let cleanAddr = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanAddr.isEmpty {
            self.address = cleanAddr
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast(Language.get("Branches_Pickup_Verified", alter: "تم اعتماد نقطة استلام الشحنات للفرع"), isError: false)
    }

    func clearCoordinates() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        self.latitude = nil
        self.longitude = nil
        self.locationPoints = nil
        self.didExplicitlyClearCoordinates = true
        showToast(Language.get("Branches_CoordsCleared", alter: "تم مسح إحداثيات الفرع"), isError: false)
    }

    func generateAutoCode() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        self.code = PPBranchModel.canonicalBranchCode(forSeed: nil)
        showToast(Language.get("Branches_CodeCopied", alter: "تم توليد الرمز تلقائياً"), isError: false)
    }

    func copyToClipboard(text: String, label: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        UIPasteboard.general.string = clean
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        showToast(label, isError: false)
    }

    func openInAppleMaps() {
        guard let coord = coordinate2D else { return }
        let encodedName = effectiveDisplayName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Branch"
        let urlStr = "https://maps.apple.com/?ll=\(coord.latitude),\(coord.longitude)&q=\(encodedName)"
        if let url = URL(string: urlStr), UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        }
    }

    func showToast(_ message: String, isError: Bool) {
        self.toastMessage = message
        self.isErrorToast = isError
        Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if self.toastMessage == message {
                self.toastMessage = nil
            }
        }
    }

    // MARK: - Active Staff Manager Directory (FIRECORE Redacted Projection)

    func loadManagerDirectoryIfNeeded(force: Bool = false) {
        if !force && (!managerOptions.isEmpty || isLoadingManagers) { return }
        isLoadingManagers = true
        managerLoadError = nil

        let callable = Functions.functions(region: "us-central1").httpsCallable("adminBranchCommand")
        callable.call(["action": "list_managers"]) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isLoadingManagers = false
                if let error {
                    self.managerLoadError = error.localizedDescription
                    return
                }
                guard let dict = result?.data as? [String: Any],
                      let rawList = dict["managers"] as? [[String: Any]] else {
                    self.managerOptions = []
                    return
                }
                self.managerOptions = rawList.compactMap { row in
                    guard let uid = row["uid"] as? String, !uid.isEmpty else { return nil }
                    let name = (row["displayName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    return BranchManagerOption(
                        uid: uid,
                        displayName: (name?.isEmpty == false ? name! : uid),
                        role: (row["role"] as? String) ?? "staff",
                        email: (row["email"] as? String) ?? ""
                    )
                }
            }
        }
    }

    func selectManager(_ option: BranchManagerOption) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        self.managerId = option.uid
        self.managerName = option.displayName
        self.isPickingManager = false
    }

    func clearManager() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        self.managerId = ""
        self.managerName = ""
        self.isPickingManager = false
    }

    // MARK: - Conflict Reload

    func reloadLatestFromFirestore() {
        guard let docID = persistedBranchID, !docID.isEmpty else { return }
        isReloadingConflict = true
        Firestore.firestore().collection(kPPBranchesCol).document(docID).getDocument { [weak self] snapshot, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isReloadingConflict = false
                if let error {
                    self.showToast(error.localizedDescription, isError: true)
                    return
                }
                guard let data = snapshot?.data() else {
                    self.showToast(Language.get("Error_Generic", alter: "تعذر تحميل أحدث بيانات الفرع"), isError: true)
                    return
                }
                let fresh = PPBranchModel.fromDictionary(data, withID: docID)
                self.applyFreshModel(fresh)
                self.hasRevisionConflict = false
                self.validationError = nil
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }

    private func applyFreshModel(_ fresh: PPBranchModel) {
        self.originalBranch = fresh
        self.currentRevision = fresh.revision
        self.nameAr = fresh.nameAr
        self.nameEn = fresh.nameEn
        self.code = fresh.code
        self.address = fresh.address
        self.city = fresh.city ?? ""
        self.zoneNumber = fresh.zoneNumber ?? ""
        self.streetNumber = fresh.streetNumber ?? ""
        self.buildingNumber = fresh.buildingNumber ?? ""
        self.phone = fresh.phone
        self.whatsapp = fresh.whatsapp ?? ""
        self.email = fresh.email ?? ""
        if fresh.hasCoordinates, PPBranchModel.isValidLatitude(fresh.latitude, longitude: fresh.longitude) {
            self.latitude = fresh.latitude
            self.longitude = fresh.longitude
            self.locationPoints = fresh.locationPoints
            self.didExplicitlyClearCoordinates = false
        } else {
            self.latitude = nil
            self.longitude = nil
            self.locationPoints = nil
        }
        self.stockMode = fresh.stockMode
        self.isActive = fresh.isActive
        self.isDefault = fresh.isDefault
        self.isConsumerAppStock = fresh.isConsumerAppStock
        for cap in BranchCapabilityDescriptor.allCases {
            self.capabilities[cap.rawValue] = fresh.hasCapability(cap.rawValue)
        }
        self.operatingHours = fresh.operatingHours ?? ""
        self.taxNumber = fresh.taxNumber ?? ""
        self.crNumber = fresh.crNumber ?? ""
        self.managerId = fresh.managerId ?? ""
        self.managerName = fresh.managerName ?? ""
        self.initialFingerprint = computeFingerprint()
    }

    // MARK: - Retry Consumer Stock Sync

    func retryConsumerStockSync() {
        guard let branchID = persistedBranchID, !branchID.isEmpty, !isRetryingSync else { return }
        isRetryingSync = true
        Functions.functions(region: "us-central1").httpsCallable("syncConsumerBranchStock").call(["branchId": branchID]) { [weak self] _, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isRetryingSync = false
                if let error {
                    self.syncFailureMessage = error.localizedDescription
                    self.showToast(error.localizedDescription, isError: true)
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                } else {
                    self.syncFailureMessage = nil
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    let msg = Language.get("Branches_UserAppStock_Success", alter: "تم اعتماد مخزون هذا الفرع ومزامنة منتجات تطبيق العملاء بنجاح.")
                    self.onSaved?(msg)
                }
            }
        }
    }

    // MARK: - Save via FIRECORE `adminBranchCommand`

    func saveBranch() {
        guard canManage, !isSaving else { return }

        let trimmedAr = nameAr.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEn = nameEn.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedCode = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmedAr.isEmpty && trimmedEn.isEmpty {
            failValidation(Language.get("Branches_Name_Required", alter: "اسم الفرع مطلوب."))
            return
        }
        if !PPBranchFormatters.isValidEmail(trimmedEmail) {
            failValidation(Language.get("Branches_InvalidEmail", alter: "صيغة البريد الإلكتروني غير صحيحة."))
            return
        }
        if isDefault && !isActive {
            failValidation(Language.get("Branches_Cannot_Set_Inactive_Default", alter: "فعّل الفرع أولاً قبل تعيينه كفرع رئيسي افتراضي."))
            return
        }
        if isConsumerAppStock && !isActive {
            failValidation(Language.get("Branches_Cannot_Deactivate_ConsumerStock", alter: "لا يمكن تعطيل فرع مخزون تطبيق العملاء قبل تعيين فرع آخر."))
            return
        }

        self.validationError = nil
        self.hasRevisionConflict = false
        self.syncFailureMessage = nil
        self.isSaving = true

        var payload: [String: Any] = [
            "action": "save",
            "nameAr": trimmedAr,
            "nameEn": trimmedEn,
            "address": address.trimmingCharacters(in: .whitespacesAndNewlines),
            "city": city.trimmingCharacters(in: .whitespacesAndNewlines),
            "zoneNumber": zoneNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            "streetNumber": streetNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            "buildingNumber": buildingNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            "phone": phone.trimmingCharacters(in: .whitespacesAndNewlines),
            "whatsapp": whatsapp.trimmingCharacters(in: .whitespacesAndNewlines),
            "email": trimmedEmail,
            "stockMode": stockMode == .branch ? "branch" : "perAgent",
            "isActive": isActive,
            "isDefault": isDefault,
            "isConsumerAppStock": isConsumerAppStock,
            "capabilities": capabilities,
            // Always send optional compliance/governance keys explicitly so empty strings trigger FieldValue.delete()
            "operatingHours": operatingHours.trimmingCharacters(in: .whitespacesAndNewlines),
            "taxNumber": taxNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            "crNumber": crNumber.trimmingCharacters(in: .whitespacesAndNewlines),
            "managerId": managerId.trimmingCharacters(in: .whitespacesAndNewlines),
        ]

        if !trimmedCode.isEmpty {
            payload["code"] = trimmedCode
        }

        if let lat = latitude, let lng = longitude, PPBranchModel.isValidLatitude(lat, longitude: lng) {
            payload["latitude"] = lat
            payload["longitude"] = lng
            payload["locationPoints"] = String(format: "%.6f,%.6f", lat, lng)
        } else if didExplicitlyClearCoordinates {
            payload["clearCoordinates"] = true
        }

        if let existingID = persistedBranchID, !existingID.isEmpty {
            payload["branchId"] = existingID
            payload["expectedRevision"] = currentRevision
        }

        let wasEditing = isEditing
        let callable = Functions.functions(region: "us-central1").httpsCallable("adminBranchCommand")
        callable.call(payload) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSaving = false

                if let error {
                    let nsErr = error as NSError
                    let details = nsErr.userInfo[FunctionsErrorDetailsKey] as? [String: Any]
                    let domainCode = details?["domainCode"] as? String
                    if domainCode == "BRANCH_REVISION_CONFLICT" || nsErr.code == FunctionsErrorCode.aborted.rawValue {
                        self.hasRevisionConflict = true
                    }
                    self.validationError = error.localizedDescription
                    self.showToast(error.localizedDescription, isError: true)
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    return
                }

                let response = result?.data as? [String: Any] ?? [:]
                let savedID = (response["branchId"] as? String) ?? self.persistedBranchID ?? ""
                if !savedID.isEmpty {
                    self.persistedBranchID = savedID
                    self.isEditing = true
                }
                if let newRev = response["revision"] as? Int {
                    self.currentRevision = newRev
                }
                if let branchDict = response["branch"] as? [String: Any], !savedID.isEmpty {
                    let updated = PPBranchModel.fromDictionary(branchDict, withID: savedID)
                    self.originalBranch = updated
                    self.code = updated.code
                    self.managerName = updated.managerName ?? ""
                }
                self.didExplicitlyClearCoordinates = false
                self.initialFingerprint = self.computeFingerprint()

                if self.isDefault && self.isActive && !savedID.isEmpty {
                    PPBranchContextManager.shared().applySystemDefaultBranchChange(savedID, completion: nil)
                } else {
                    PPBranchContextManager.shared().reloadAvailableBranches(completion: nil)
                }

                // Surface consumerStockSync failure honestly — never swallow!
                if let sync = response["consumerStockSync"] as? [String: Any], (sync["ok"] as? Bool) == false {
                    let syncErr = (sync["error"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.syncFailureMessage = (syncErr?.isEmpty == false ? syncErr : Language.get("Error_Generic", alter: "تعذرت المزامنة"))
                    self.showToast(Language.get("Branches_SyncFailed_Title", alter: "تم حفظ الفرع ولكن تعذرت مزامنة مخزون العملاء"), isError: true)
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    return
                }

                UINotificationFeedbackGenerator().notificationOccurred(.success)
                let msg = wasEditing
                    ? Language.get("Branches_Updated", alter: "تم تحديث الفرع بنجاح.")
                    : Language.get("Branches_Created", alter: "تم إنشاء الفرع بنجاح.")
                self.onSaved?(msg)
            }
        }
    }

    private func failValidation(_ message: String) {
        self.validationError = message
        showToast(message, isError: true)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

// MARK: - iPhone Architecture (`PPBranchEditorPhoneView`)

struct PPBranchEditorPhoneView: View {
    @ObservedObject var state: BranchEditorState
    let onDismiss: () -> Void
    let onSave: () -> Void
    let onDelete: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            phoneHeader

            ScrollView {
                VStack(spacing: AdminSpacing.lg) {
                    BranchHeroIdentityCard(state: state)

                    if state.hasRevisionConflict {
                        BranchConflictRecoveryBanner(state: state)
                    }
                    if let syncMsg = state.syncFailureMessage {
                        BranchSyncRecoveryBanner(message: syncMsg, isRetrying: state.isRetryingSync) {
                            state.retryConsumerStockSync()
                        }
                    }
                    if let err = state.validationError, !state.hasRevisionConflict {
                        BranchActionableErrorBanner(message: err)
                    }

                    // 1. Spatial Pickup Point & Qatar National Address
                    phoneSpatialPickupSection

                    // 2. Official Bilingual Identity & Canonical Code
                    phoneIdentitySection

                    // 3. Multi-Channel Contact (Phone / WhatsApp / Email)
                    phoneContactSection

                    // 4. Inventory Topology & Operational Capabilities
                    BranchInventoryTopologyCard(state: state)
                    BranchCapabilitiesMatrixCard(state: state)

                    // 5. Operational Governance & Flags
                    BranchOperationalTogglesCard(state: state)

                    // 6. Enterprise Compliance, Hours & Manager Assignment
                    BranchEnterpriseDataCard(state: state)

                    // 7. Audit & Revision Ledger
                    if state.isEditing {
                        BranchAuditTelemetryCard(state: state)
                    }

                    // 8. Administrative Archive (Safe Soft-Delete)
                    if state.isEditing && state.canManage {
                        phoneDangerZone
                    }

                    Spacer().frame(height: 110)
                }
                .padding(.horizontal, AdminSpacing.screenMargin)
                .padding(.top, AdminSpacing.base)
            }
            .scrollDismissesKeyboard(.interactively)

            phoneBottomDock
        }
        .background(AdminSurface.background.ignoresSafeArea())
    }

    private var phoneHeader: some View {
        HStack(spacing: AdminSpacing.md) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(AdminType.bodyBold)
                    .foregroundColor(AdminSurface.primaryText)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(AdminSurface.borderSubtle, lineWidth: 0.8))
            }
            .buttonStyle(BranchPressStyle())
            .accessibilityLabel(Language.get("Cancel", alter: "إلغاء"))
            .accessibilityIdentifier("branchEditor.close")

            VStack(alignment: .leading, spacing: 2) {
                Text(state.isEditing ? Language.get("Branches_Edit", alter: "تعديل الفرع") : Language.get("Branches_New", alter: "فرع جديد"))
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.primaryText)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Circle()
                        .fill(state.isActive ? AdminSurface.emerald : AdminSurface.amber)
                        .frame(width: 7, height: 7)
                    Text(state.isActive ? Language.get("Branches_Status_Active", alter: "الفرع نشط") : Language.get("Branches_Status_Inactive", alter: "الفرع غير نشط"))
                        .font(AdminType.caption1)
                        .foregroundColor(AdminSurface.secondaryText)
                }
            }

            Spacer(minLength: 4)

            BranchReadinessRingBadge(ratio: state.completionRatio, label: state.completionPercentageText)
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .overlay(Divider(), alignment: .bottom)
    }

    private var phoneSpatialPickupSection: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_PickupTitle", alter: "نقطة استلام الشحنات وتوجيه المناديب"),
                icon: "box.truck.badge.clock.fill"
            )

            AdminCard {
                VStack(spacing: AdminSpacing.md) {
                    BranchPickupStatusCallout(hasCoordinates: state.hasCoordinates)

                    if state.hasCoordinates, let coord = state.coordinate2D {
                        VStack(spacing: 10) {
                            ZStack(alignment: .bottomTrailing) {
                                BranchMiniMapPreview(coordinate: coord)
                                    .frame(height: 150)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(AdminSurface.borderSubtle, lineWidth: 0.8)
                                    )

                                Button {
                                    state.openInAppleMaps()
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "arrow.up.right.square.fill")
                                        Text(Language.get("Branches_OpenInMaps", alter: "معاينة في الخرائط"))
                                    }
                                    .font(AdminType.caption2Bold)
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.black.opacity(0.65), in: Capsule())
                                }
                                .frame(minHeight: 36)
                                .padding(8)
                                .accessibilityIdentifier("branchEditor.openInMaps")
                            }

                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 8) {
                                    coordinatePill(coord)
                                    Spacer(minLength: 4)
                                    editLocationButton
                                    clearLocationButton
                                }
                                VStack(alignment: .leading, spacing: 8) {
                                    coordinatePill(coord)
                                    HStack(spacing: 8) {
                                        editLocationButton
                                        clearLocationButton
                                    }
                                }
                            }
                        }
                    } else {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            state.isPickingLocation = true
                        } label: {
                            VStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(AdminSurface.primary.opacity(0.12))
                                        .frame(width: 56, height: 56)
                                    Image(systemName: "mappin.and.ellipse")
                                        .font(.system(size: 26))
                                        .foregroundColor(AdminSurface.primary)
                                }

                                VStack(spacing: 4) {
                                    Text(Language.get("Branches_No_Coords", alter: "لم يتم تحديد نقطة الخريطة بعد"))
                                        .font(AdminType.headline)
                                        .foregroundColor(AdminSurface.primaryText)
                                    Text(Language.get("Branches_SelectLocationPrompt", alter: "انقر لتحديد موقع الفرع بدقة لربطه مع مناديب التوصيل"))
                                        .font(AdminType.caption1)
                                        .foregroundColor(AdminSurface.secondaryText)
                                        .multilineTextAlignment(.center)
                                }

                                HStack(spacing: 6) {
                                    Image(systemName: "map.fill")
                                    Text(Language.get("Branches_LocationPicker_CTA", alter: "تحديد موقع الفرع على الخريطة"))
                                }
                                .font(AdminType.subheadlineBold)
                                .foregroundColor(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(AdminSurface.primary, in: Capsule())
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                            .padding(.horizontal, 12)
                            .background(AdminSurface.control.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(AdminSurface.primary.opacity(0.4), style: StrokeStyle(lineWidth: 1.2, dash: [6, 4]))
                            )
                        }
                        .buttonStyle(BranchPressStyle())
                        .accessibilityIdentifier("branchEditor.pickLocation")
                    }

                    Divider().padding(.horizontal, AdminSpacing.xs)

                    BranchInputField(
                        title: Language.get("Branches_Address", alter: "العنوان"),
                        placeholder: Language.get("Branches_Address_Placeholder", alter: "مثال: طريق سلوى، الدوحة، قطر"),
                        text: $state.address,
                        icon: "mappin.circle.fill"
                    )

                    BranchBluePlateGrid(state: state)
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }

    private func coordinatePill(_ coord: CLLocationCoordinate2D) -> some View {
        let formatted = PPBranchFormatters.bidiIsolated(String(format: "%.5f° N, %.5f° E", coord.latitude, coord.longitude))
        return HStack(spacing: 4) {
            Image(systemName: "location.north.line.fill")
                .font(AdminType.caption2)
                .foregroundColor(AdminSurface.primary)
            Text(formatted)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundColor(AdminSurface.primaryText)
                .environment(\.layoutDirection, .leftToRight)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AdminSurface.control, in: Capsule())
    }

    private var editLocationButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            state.isPickingLocation = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "pencil.and.outline")
                Text(Language.get("Branches_LocationPicker_EditCTA", alter: "تعديل على الخريطة"))
            }
            .font(AdminType.caption1Bold)
            .foregroundColor(AdminSurface.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(AdminSurface.primary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(BranchPressStyle())
        .accessibilityIdentifier("branchEditor.editLocation")
    }

    private var clearLocationButton: some View {
        Button {
            state.clearCoordinates()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(AdminType.subheadlineBold)
                .foregroundColor(AdminSurface.secondaryText)
                .frame(width: 36, height: 36)
                .background(AdminSurface.control, in: Circle())
        }
        .buttonStyle(BranchPressStyle())
        .accessibilityLabel(Language.get("Branches_ClearCoords", alter: "مسح الإحداثيات"))
        .accessibilityIdentifier("branchEditor.clearLocation")
    }

    private var phoneIdentitySection: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_Info", alter: "المعلومات"),
                icon: "signature"
            )

            AdminCard {
                VStack(spacing: AdminSpacing.md) {
                    BranchInputField(
                        title: Language.get("Branches_Name_Ar", alter: "الاسم (AR)"),
                        placeholder: Language.get("Branches_NameAr_Placeholder", alter: "مثال: فرع اللؤلؤة - الدوحة"),
                        text: $state.nameAr,
                        icon: "character.arabic"
                    )

                    Divider().padding(.horizontal, AdminSpacing.xs)

                    BranchInputField(
                        title: Language.get("Branches_Name_En", alter: "الاسم (EN)"),
                        placeholder: Language.get("Branches_NameEn_Placeholder", alter: "e.g. The Pearl Branch - Doha"),
                        text: $state.nameEn,
                        icon: "textformat"
                    )

                    Divider().padding(.horizontal, AdminSpacing.xs)

                    BranchCodeInputBlock(state: state)
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }

    private var phoneContactSection: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_Contact", alter: "جهات الاتصال"),
                icon: "phone.circle.fill"
            )

            AdminCard {
                VStack(spacing: AdminSpacing.md) {
                    BranchPhoneField(
                        title: Language.get("Branches_Phone", alter: "الهاتف"),
                        text: $state.phone,
                        isWhatsApp: false
                    )

                    Divider().padding(.horizontal, AdminSpacing.xs)

                    BranchPhoneField(
                        title: Language.get("Branches_WhatsApp", alter: "واتساب الفرع"),
                        text: $state.whatsapp,
                        isWhatsApp: true
                    )

                    Divider().padding(.horizontal, AdminSpacing.xs)

                    BranchInputField(
                        title: Language.get("Branches_Email", alter: "البريد الإلكتروني للفرع"),
                        placeholder: Language.get("Branches_Email_Placeholder", alter: "branch@purepets.qa"),
                        text: $state.email,
                        icon: "envelope.fill",
                        keyboard: .emailAddress,
                        isLTRValue: true
                    )
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }

    private var phoneDangerZone: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_Archive_Title", alter: "أرشفة الفرع"),
                icon: "archivebox.fill",
                tint: Color(uiColor: .ppError)
            )

            AdminCard {
                VStack(alignment: .leading, spacing: 12) {
                    if let blocker = state.archiveBlockerMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "lock.fill")
                                .foregroundColor(Color(uiColor: .ppError))
                                .font(AdminType.subheadline)
                            Text(blocker)
                                .font(AdminType.footnote)
                                .foregroundColor(Color(uiColor: .ppError))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .background(Color(uiColor: .ppError).opacity(0.08), in: RoundedRectangle(cornerRadius: AdminRadius.small, style: .continuous))
                    } else {
                        Text(Language.get("Branches_Archive_SafeHint", alter: "تُخفي الأرشفة الفرع من التشغيل مع الحفاظ الكامل على سجل الطلبات والتدقيق المالي."))
                            .font(AdminType.footnote)
                            .foregroundColor(AdminSurface.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        onDelete()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "archivebox.fill")
                                .font(AdminType.bodyBold)
                            Text(Language.get("Branches_Archive_Action", alter: "أرشفة الفرع"))
                                .font(AdminType.headline)
                        }
                        .foregroundColor(state.canDelete ? Color(uiColor: .ppError) : Color(uiColor: .ppError).opacity(0.4))
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 48)
                        .background(
                            Color(uiColor: .ppError).opacity(state.canDelete ? 0.10 : 0.04),
                            in: RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous)
                                .stroke(Color(uiColor: .ppError).opacity(state.canDelete ? 0.25 : 0.10), lineWidth: 1)
                        )
                    }
                    .disabled(!state.canDelete)
                    .buttonStyle(BranchPressStyle())
                    .accessibilityIdentifier("branchEditor.archiveButton")
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }

    private var phoneBottomDock: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onDismiss()
                } label: {
                    Text(Language.get("Cancel", alter: "إلغاء"))
                        .font(AdminType.headline)
                        .foregroundColor(AdminSurface.secondaryText)
                        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 104)
                        .frame(minHeight: 52)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous))
                }
                .buttonStyle(BranchPressStyle())

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onSave()
                } label: {
                    HStack(spacing: 8) {
                        if state.isSaving {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "checkmark.circle.fill")
                                .font(AdminType.headline)
                        }
                        Text(state.isEditing ? Language.get("Save", alter: "حفظ") : Language.get("Branches_New", alter: "فرع جديد"))
                            .font(AdminType.headline)
                    }
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 52)
                    .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous))
                    .shadow(color: AdminSurface.primary.opacity(0.24), radius: 8, y: 4)
                }
                .disabled(state.isSaving || !state.canManage)
                .buttonStyle(BranchPressStyle())
                .accessibilityIdentifier("branchEditor.saveButton")
            }
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.top, 10)
            .padding(.bottom, 16)
        }
        .background(.ultraThinMaterial)
    }
}

// MARK: - iPad Architecture (`PPBranchEditorPadView`)

struct PPBranchEditorPadView: View {
    @ObservedObject var state: BranchEditorState
    let onDismiss: () -> Void
    let onSave: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            padTopBar

            HStack(spacing: 0) {
                padLeadingDossier
                    .frame(width: 390)
                    .background(AdminSurface.backgroundSecondary.opacity(0.6))
                    .overlay(Divider(), alignment: .trailing)

                padTrailingWorkdesk
            }
        }
        .background(AdminSurface.background.ignoresSafeArea())
    }

    private var padTopBar: some View {
        HStack(spacing: 16) {
            Button {
                onDismiss()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "xmark")
                    Text(Language.get("Cancel", alter: "إلغاء"))
                }
                .font(AdminType.subheadlineBold)
                .foregroundColor(AdminSurface.secondaryText)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.small, style: .continuous))
            }
            .buttonStyle(BranchPressStyle())
            .hoverEffect(.highlight)
            .keyboardShortcut(.escape)
            .accessibilityIdentifier("branchEditor.close")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(state.isEditing ? Language.get("Branches_Edit", alter: "تعديل الفرع") : Language.get("Branches_New", alter: "فرع جديد"))
                        .font(AdminType.title3Bold)
                        .foregroundColor(AdminSurface.primaryText)

                    if state.isDefault {
                        HStack(spacing: 4) {
                            Image(systemName: "crown.fill")
                            Text(Language.get("Branches_Default", alter: "الرئيسي"))
                        }
                        .font(AdminType.caption2Bold)
                        .foregroundColor(Color(uiColor: .ppWarning))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(uiColor: .ppWarning).opacity(0.15), in: Capsule())
                    }

                    if state.isConsumerAppStock {
                        HStack(spacing: 4) {
                            Image(systemName: "iphone")
                            Text(Language.get("Branches_UserAppStock_Badge", alter: "مخزون تطبيق العملاء"))
                        }
                        .font(AdminType.caption2Bold)
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(AdminSurface.primary, in: Capsule())
                    }
                }

                Text(state.effectiveDisplayName)
                    .font(AdminType.caption1)
                    .foregroundColor(AdminSurface.secondaryText)
            }

            Spacer()

            BranchReadinessRingBadge(ratio: state.completionRatio, label: state.completionPercentageText)

            Button {
                onSave()
            } label: {
                HStack(spacing: 8) {
                    if state.isSaving {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "checkmark")
                            .font(AdminType.subheadlineBold)
                    }
                    Text(state.isEditing ? Language.get("Save", alter: "حفظ") : Language.get("Branches_New", alter: "فرع جديد"))
                        .font(AdminType.headline)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous))
                .shadow(color: AdminSurface.primary.opacity(0.20), radius: 6, y: 3)
            }
            .disabled(state.isSaving || !state.canManage)
            .buttonStyle(BranchPressStyle())
            .hoverEffect(.lift)
            .keyboardShortcut("s", modifiers: .command)
            .accessibilityIdentifier("branchEditor.saveButton")
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .overlay(Divider(), alignment: .bottom)
    }

    private var padLeadingDossier: some View {
        ScrollView {
            VStack(spacing: AdminSpacing.lg) {
                // Identity & Status Emblem
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(AdminSurface.primary.opacity(0.12))
                            .frame(width: 84, height: 84)
                        Image(systemName: state.isDefault ? "building.columns.fill" : "building.2.crop.circle.fill")
                            .font(AdminType.largeTitle)
                            .foregroundColor(AdminSurface.primary)
                    }

                    VStack(spacing: 4) {
                        Text(state.effectiveDisplayName)
                            .font(AdminType.title3Bold)
                            .foregroundColor(AdminSurface.primaryText)
                            .multilineTextAlignment(.center)
                        Text(state.effectiveSubtitle)
                            .font(AdminType.subheadline)
                            .foregroundColor(AdminSurface.secondaryText)
                    }

                    HStack(spacing: 8) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(state.isActive ? AdminSurface.emerald : AdminSurface.amber)
                                .frame(width: 8, height: 8)
                            Text(state.isActive ? Language.get("Active", alter: "نشط") : Language.get("Branches_Filter_Inactive", alter: "غير نشط"))
                                .font(AdminType.caption1Bold)
                                .foregroundColor(state.isActive ? AdminSurface.emerald : AdminSurface.amber)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(AdminSurface.control, in: Capsule())

                        if state.hasCoordinates {
                            HStack(spacing: 4) {
                                Image(systemName: "box.truck.fill")
                                Text(Language.get("Branches_Pickup_Verified", alter: "نقطة استلام"))
                            }
                            .font(AdminType.caption2Bold)
                            .foregroundColor(AdminSurface.emerald)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(AdminSurface.emerald.opacity(0.12), in: Capsule())
                        }
                    }
                }
                .padding(.top, AdminSpacing.base)

                // 5-Pillar Readiness Breakdown
                BranchReadinessBreakdownCard(pillars: state.readinessPillars)

                // Mini Map Preview in Sidebar
                if state.hasCoordinates, let coord = state.coordinate2D {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(Language.get("Branches_Coords_Label", alter: "إحداثيات نقطة الاستلام"))
                            .font(AdminType.caption1Bold)
                            .foregroundColor(AdminSurface.secondaryText)

                        BranchMiniMapPreview(coordinate: coord)
                            .frame(height: 156)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AdminSurface.borderSubtle, lineWidth: 0.8))

                        HStack {
                            Text(PPBranchFormatters.bidiIsolated(String(format: "%.5f° N, %.5f° E", coord.latitude, coord.longitude)))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundColor(AdminSurface.secondaryText)
                                .environment(\.layoutDirection, .leftToRight)
                            Spacer()
                            Button {
                                state.isPickingLocation = true
                            } label: {
                                Text(Language.get("Edit", alter: "تعديل"))
                                    .font(AdminType.caption2Bold)
                                    .foregroundColor(AdminSurface.primary)
                            }
                            .frame(minHeight: 32)
                        }
                    }
                    .padding(14)
                    .background(AdminSurface.control.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                if state.isEditing {
                    BranchAuditTelemetryCard(state: state)
                }

                Spacer().frame(height: 40)
            }
            .padding(.horizontal, AdminSpacing.base)
        }
    }

    private var padTrailingWorkdesk: some View {
        ScrollView {
            VStack(spacing: AdminSpacing.lg) {
                if state.hasRevisionConflict {
                    BranchConflictRecoveryBanner(state: state)
                }
                if let syncMsg = state.syncFailureMessage {
                    BranchSyncRecoveryBanner(message: syncMsg, isRetrying: state.isRetryingSync) {
                        state.retryConsumerStockSync()
                    }
                }
                if let err = state.validationError, !state.hasRevisionConflict {
                    BranchActionableErrorBanner(message: err)
                }

                padSpatialPickupCard
                padIdentityBlock
                padContactBlock
                BranchInventoryTopologyCard(state: state)
                BranchCapabilitiesMatrixCard(state: state)
                BranchOperationalTogglesCard(state: state)
                BranchEnterpriseDataCard(state: state)

                if state.isEditing && state.canManage {
                    padDangerZone
                }

                Spacer().frame(height: 60)
            }
            .padding(.horizontal, AdminSpacing.xl)
            .padding(.top, AdminSpacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var padSpatialPickupCard: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_PickupTitle", alter: "نقطة استلام الشحنات وتوجيه المناديب"),
                icon: "box.truck.badge.clock.fill"
            )

            AdminCard {
                VStack(spacing: AdminSpacing.md) {
                    HStack(spacing: 12) {
                        BranchPickupStatusCallout(hasCoordinates: state.hasCoordinates)

                        VStack(spacing: 6) {
                            Button {
                                state.isPickingLocation = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: state.hasCoordinates ? "pencil.and.outline" : "map.fill")
                                    Text(state.hasCoordinates
                                         ? Language.get("Branches_LocationPicker_EditCTA", alter: "تعديل على الخريطة")
                                         : Language.get("Branches_LocationPicker_CTA", alter: "تحديد على الخريطة"))
                                }
                                .font(AdminType.subheadlineBold)
                                .foregroundColor(.white)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 40)
                                .background(AdminSurface.primary, in: Capsule())
                            }
                            .buttonStyle(BranchPressStyle())
                            .accessibilityIdentifier("branchEditor.pickLocation")

                            if state.hasCoordinates {
                                Button {
                                    state.clearCoordinates()
                                } label: {
                                    Text(Language.get("Branches_ClearCoords", alter: "مسح الإحداثيات"))
                                        .font(AdminType.caption2Bold)
                                        .foregroundColor(AdminSurface.secondaryText)
                                }
                                .frame(minHeight: 30)
                                .accessibilityIdentifier("branchEditor.clearLocation")
                            }
                        }
                    }

                    Divider()

                    BranchInputField(
                        title: Language.get("Branches_Address", alter: "العنوان"),
                        placeholder: Language.get("Branches_Address_Placeholder", alter: "مثال: طريق سلوى، الدوحة، قطر"),
                        text: $state.address,
                        icon: "mappin.circle.fill"
                    )

                    BranchBluePlateGrid(state: state)
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }

    private var padIdentityBlock: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_Info", alter: "المعلومات"),
                icon: "signature"
            )

            AdminCard {
                VStack(spacing: AdminSpacing.md) {
                    HStack(spacing: 16) {
                        BranchInputField(
                            title: Language.get("Branches_Name_Ar", alter: "الاسم (AR)"),
                            placeholder: Language.get("Branches_NameAr_Placeholder", alter: "مثال: فرع اللؤلؤة - الدوحة"),
                            text: $state.nameAr,
                            icon: "character.arabic"
                        )
                        BranchInputField(
                            title: Language.get("Branches_Name_En", alter: "الاسم (EN)"),
                            placeholder: Language.get("Branches_NameEn_Placeholder", alter: "e.g. The Pearl Branch - Doha"),
                            text: $state.nameEn,
                            icon: "textformat"
                        )
                    }

                    Divider()

                    BranchCodeInputBlock(state: state)
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }

    private var padContactBlock: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_Contact", alter: "جهات الاتصال"),
                icon: "phone.circle.fill"
            )

            AdminCard {
                VStack(spacing: AdminSpacing.md) {
                    HStack(spacing: 16) {
                        BranchPhoneField(
                            title: Language.get("Branches_Phone", alter: "الهاتف"),
                            text: $state.phone,
                            isWhatsApp: false
                        )
                        BranchPhoneField(
                            title: Language.get("Branches_WhatsApp", alter: "واتساب الفرع"),
                            text: $state.whatsapp,
                            isWhatsApp: true
                        )
                    }

                    Divider()

                    BranchInputField(
                        title: Language.get("Branches_Email", alter: "البريد الإلكتروني للفرع"),
                        placeholder: Language.get("Branches_Email_Placeholder", alter: "branch@purepets.qa"),
                        text: $state.email,
                        icon: "envelope.fill",
                        keyboard: .emailAddress,
                        isLTRValue: true
                    )
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }

    private var padDangerZone: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_Archive_Title", alter: "أرشفة الفرع"),
                icon: "archivebox.fill",
                tint: Color(uiColor: .ppError)
            )

            AdminCard {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Language.get("Branches_Archive_Action", alter: "أرشفة الفرع"))
                            .font(AdminType.bodyBold)
                            .foregroundColor(Color(uiColor: .ppError))

                        if let blocker = state.archiveBlockerMessage {
                            Text(blocker)
                                .font(AdminType.caption1)
                                .foregroundColor(Color(uiColor: .ppError))
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text(Language.get("Branches_Archive_SafeHint", alter: "تُخفي الأرشفة الفرع من التشغيل مع الحفاظ الكامل على سجل الطلبات والتدقيق المالي."))
                                .font(AdminType.caption1)
                                .foregroundColor(AdminSurface.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer()

                    Button {
                        onDelete()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "archivebox.fill")
                            Text(Language.get("Branches_Archive_Action", alter: "أرشفة الفرع"))
                        }
                        .font(AdminType.subheadlineBold)
                        .foregroundColor(state.canDelete ? Color(uiColor: .ppError) : Color(uiColor: .ppError).opacity(0.4))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Color(uiColor: .ppError).opacity(state.canDelete ? 0.10 : 0.04), in: RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous))
                    }
                    .disabled(!state.canDelete)
                    .buttonStyle(BranchPressStyle())
                    .accessibilityIdentifier("branchEditor.archiveButton")
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }
}

// MARK: - Spatial Pickup Status Callout (Honest Verified vs Missing)

struct BranchPickupStatusCallout: View {
    let hasCoordinates: Bool

    var body: some View {
        let accent = hasCoordinates ? AdminSurface.emerald : AdminSurface.amber
        let symbol = hasCoordinates ? "shippingbox.and.arrow.backward.fill" : "exclamationmark.triangle.fill"
        let title = hasCoordinates
            ? Language.get("Branches_Pickup_Verified", alter: "نقطة استلام معتمدة لمندوبي التوصيل")
            : Language.get("Branches_Pickup_Unverified_Title", alter: "إحداثيات نقطة الاستلام غير محددة")
        let desc = hasCoordinates
            ? Language.get("Branches_Pickup_Notice", alter: "تحدد هذه الإحداثيات النقطة الدقيقة التي يتوجه إليها مندوب التوصيل لاستلام الشحنات من هذا الفرع.")
            : Language.get("Branches_Pickup_Unverified_Desc", alter: "حدّد موقع الفرع على الخريطة ليتمكن مندوبو التوصيل من استلام الشحنات بدقة.")

        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(accent.opacity(0.16))
                    .frame(width: 34, height: 34)
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(accent)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AdminType.caption1Bold)
                    .foregroundColor(AdminSurface.primaryText)
                Text(desc)
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(accent.opacity(0.28), lineWidth: 0.8)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(hasCoordinates ? "branchEditor.pickupVerifiedBanner" : "branchEditor.pickupUnverifiedBanner")
    }
}

// MARK: - Qatar Blue Plate Structured Address Grid

struct BranchBluePlateGrid: View {
    @ObservedObject var state: BranchEditorState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Language.get("Branches_BluePlate_Title", alter: "العنوان الوطني (قطر)"))
                .font(AdminType.caption1Bold)
                .foregroundColor(AdminSurface.secondaryText)

            BranchInputField(
                title: Language.get("Branches_City", alter: "المدينة / البلدية"),
                placeholder: Language.get("Branches_City_Placeholder", alter: "مثال: الدوحة"),
                text: $state.city,
                icon: "building.2.crop.circle"
            )

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))

            layout {
                BranchInputField(
                    title: Language.get("Branches_ZoneNumber", alter: "المنطقة"),
                    placeholder: "45",
                    text: $state.zoneNumber,
                    icon: "number",
                    keyboard: .numbersAndPunctuation,
                    isLTRValue: true
                )
                BranchInputField(
                    title: Language.get("Branches_StreetNumber", alter: "الشارع"),
                    placeholder: "340",
                    text: $state.streetNumber,
                    icon: "road.lanes",
                    keyboard: .numbersAndPunctuation,
                    isLTRValue: true
                )
                BranchInputField(
                    title: Language.get("Branches_BuildingNumber", alter: "المبنى"),
                    placeholder: "18",
                    text: $state.buildingNumber,
                    icon: "house.fill",
                    keyboard: .numbersAndPunctuation,
                    isLTRValue: true
                )
            }
        }
    }
}

// MARK: - Canonical Code Input Block

struct BranchCodeInputBlock: View {
    @ObservedObject var state: BranchEditorState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(Language.get("Branches_Code", alter: "رمز الفرع"))
                    .font(AdminType.caption1Bold)
                    .foregroundColor(AdminSurface.secondaryText)

                Spacer()

                Button {
                    state.generateAutoCode()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                        Text(Language.get("Branches_GenerateCode", alter: "توليد تلقائي"))
                    }
                    .font(AdminType.caption2Bold)
                    .foregroundColor(AdminSurface.primary)
                }
                .frame(minHeight: 32)
            }

            HStack(spacing: 8) {
                Image(systemName: "barcode.viewfinder")
                    .foregroundColor(AdminSurface.primary)
                    .font(AdminType.body)

                TextField(Language.get("Branches_Code_Placeholder", alter: "PP-BRCH-A1B2C3D4"), text: $state.code)
                    .font(AdminType.bodyBold)
                    .foregroundColor(AdminSurface.primaryText)
                    .textInputAutocapitalization(.characters)
                    .disableAutocorrection(true)
                    .environment(\.layoutDirection, .leftToRight)

                if !state.code.isEmpty {
                    Button {
                        state.copyToClipboard(text: state.code, label: Language.get("Branches_CodeCopied", alter: "تم نسخ رمز الفرع"))
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                            .frame(width: 32, height: 32)
                    }
                    .accessibilityLabel(Language.get("Copy", alter: "نسخ"))
                }
            }
            .padding(12)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous))
        }
    }
}

// MARK: - Bidi-Safe Phone / WhatsApp Field

struct BranchPhoneField: View {
    let title: String
    @Binding var text: String
    let isWhatsApp: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(AdminType.caption1Bold)
                .foregroundColor(AdminSurface.secondaryText)

            HStack(spacing: 8) {
                Text(PPBranchFormatters.bidiIsolated("+974"))
                    .font(AdminType.bodyBold)
                    .foregroundColor(isWhatsApp ? AdminSurface.emerald : AdminSurface.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((isWhatsApp ? AdminSurface.emerald : AdminSurface.primary).opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                TextField("0000 0000", text: $text)
                    .font(AdminType.body)
                    .foregroundColor(AdminSurface.primaryText)
                    .keyboardType(.phonePad)
                    .environment(\.layoutDirection, .leftToRight)

                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                            .frame(width: 30, height: 30)
                    }
                    .accessibilityLabel(Language.get("Clear", alter: "مسح"))
                }

                if isWhatsApp, let digits = PPBranchFormatters.whatsAppDigits(text), let waUrl = URL(string: "https://wa.me/\(digits)") {
                    Button {
                        UIApplication.shared.open(waUrl)
                    } label: {
                        Image(systemName: "message.fill")
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.emerald)
                            .frame(width: 32, height: 32)
                    }
                } else if !isWhatsApp, let dial = PPBranchFormatters.dialablePhone(text), let telUrl = URL(string: "tel://\(dial)"), UIApplication.shared.canOpenURL(telUrl) {
                    Button {
                        UIApplication.shared.open(telUrl)
                    } label: {
                        Image(systemName: "phone.fill")
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.emerald)
                            .frame(width: 32, height: 32)
                    }
                }
            }
            .padding(12)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous))
        }
    }
}

// MARK: - Operational Capabilities Matrix Card

struct BranchCapabilitiesMatrixCard: View {
    @ObservedObject var state: BranchEditorState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var columns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible())]
        }
        return [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_Capabilities_Title", alter: "القدرات والخدمات التشغيلية"),
                icon: "square.grid.2x2.fill"
            )

            AdminCard {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(BranchCapabilityDescriptor.allCases) { cap in
                        let isOn = state.capabilities[cap.rawValue] ?? false
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(AdminAnimation.fast) {
                                state.capabilities[cap.rawValue] = !isOn
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: cap.symbol)
                                    .font(AdminType.subheadlineBold)
                                    .foregroundColor(isOn ? AdminSurface.primary : AdminSurface.secondaryText)
                                    .frame(width: 24)

                                Text(cap.title)
                                    .font(AdminType.footnoteBold)
                                    .foregroundColor(AdminSurface.primaryText)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)

                                Spacer(minLength: 4)

                                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                    .font(AdminType.body)
                                    .foregroundColor(isOn ? AdminSurface.primary : AdminSurface.borderSubtle)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(minHeight: 46, alignment: .leading)
                            .background(
                                isOn ? AdminSurface.primary.opacity(0.09) : AdminSurface.control,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(isOn ? AdminSurface.primary.opacity(0.35) : AdminSurface.borderSubtle.opacity(0.6), lineWidth: 0.9)
                            )
                        }
                        .buttonStyle(BranchPressStyle())
                        .accessibilityAddTraits(isOn ? [.isSelected] : [])
                        .accessibilityIdentifier("branchEditor.capability.\(cap.rawValue)")
                    }
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }
}

// MARK: - Readiness Ring & Pillar Breakdown

struct BranchReadinessRingBadge: View {
    let ratio: Double
    let label: String

    var body: some View {
        let tint = ratio >= 0.99 ? AdminSurface.emerald : (ratio >= 0.60 ? AdminSurface.primary : AdminSurface.amber)
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(AdminSurface.control, lineWidth: 2.5)
                    .frame(width: 18, height: 18)
                Circle()
                    .trim(from: 0, to: CGFloat(ratio))
                    .stroke(tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 18, height: 18)
            }
            Text(label)
                .font(AdminType.caption1Bold)
                .foregroundColor(tint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(tint.opacity(0.12), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Language.get("Branches_Readiness_Title", alter: "جاهزية البيانات"))
        .accessibilityValue(label)
    }
}

struct BranchReadinessBreakdownCard: View {
    let pillars: [BranchReadinessPillar]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Language.get("Branches_Readiness_Title", alter: "جاهزية البيانات"))
                .font(AdminType.caption1Bold)
                .foregroundColor(AdminSurface.secondaryText)

            ForEach(pillars) { pillar in
                HStack(spacing: 8) {
                    Image(systemName: pillar.isComplete ? "checkmark.circle.fill" : "circle.dashed")
                        .font(AdminType.caption1)
                        .foregroundColor(pillar.isComplete ? AdminSurface.emerald : AdminSurface.amber)
                    Text(pillar.title)
                        .font(AdminType.caption1Bold)
                        .foregroundColor(AdminSurface.primaryText)
                    Spacer()
                    Text("\(Int((pillar.ratio * 100).rounded()))%")
                        .font(AdminType.caption2Bold)
                        .foregroundColor(pillar.isComplete ? AdminSurface.emerald : AdminSurface.secondaryText)
                }
            }
        }
        .padding(14)
        .background(AdminSurface.control.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Conflict & Sync Recovery Banners

struct BranchConflictRecoveryBanner: View {
    @ObservedObject var state: BranchEditorState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Branches_Conflict_Title", alter: "تعارض في إصدار البيانات"))
                        .font(AdminType.footnoteBold)
                        .foregroundColor(AdminSurface.primaryText)
                    Text(Language.get("Branches_Conflict_Desc", alter: "تم تعديل بيانات هذا الفرع من قِبل مسؤول آخر. أعد تحميل أحدث نسخة قبل الحفظ."))
                        .font(AdminType.caption1)
                        .foregroundColor(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button {
                state.reloadLatestFromFirestore()
            } label: {
                HStack(spacing: 6) {
                    if state.isReloadingConflict {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text(Language.get("Branches_Conflict_Reload", alter: "تحميل أحدث بيانات"))
                }
                .font(AdminType.caption1Bold)
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 38)
                .background(AdminSurface.amber, in: Capsule())
            }
            .disabled(state.isReloadingConflict)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous)
                .stroke(AdminSurface.amber.opacity(0.35), lineWidth: 1)
        )
        .accessibilityIdentifier("branchEditor.conflictBanner")
    }
}

struct BranchSyncRecoveryBanner: View {
    let message: String
    let isRetrying: Bool
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Branches_SyncFailed_Title", alter: "تم حفظ الفرع ولكن تعذرت مزامنة مخزون العملاء"))
                        .font(AdminType.footnoteBold)
                        .foregroundColor(AdminSurface.primaryText)
                    Text(message)
                        .font(AdminType.caption1)
                        .foregroundColor(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button(action: onRetry) {
                HStack(spacing: 6) {
                    if isRetrying {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text(Language.get("Branches_SyncRetry_Action", alter: "إعادة مزامنة المخزون"))
                }
                .font(AdminType.caption1Bold)
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 38)
                .background(AdminSurface.primary, in: Capsule())
            }
            .disabled(isRetrying)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous)
                .stroke(AdminSurface.amber.opacity(0.35), lineWidth: 1)
        )
        .accessibilityIdentifier("branchEditor.syncRecoveryBanner")
    }
}

// MARK: - Branch Manager Picker Sheet

struct BranchManagerPickerSheet: View {
    @ObservedObject var state: BranchEditorState
    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""

    private var filtered: [BranchManagerOption] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return state.managerOptions }
        return state.managerOptions.filter {
            $0.displayName.lowercased().contains(q) ||
            $0.email.lowercased().contains(q) ||
            $0.role.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(AdminSurface.secondaryText)
                    TextField(Language.get("Branches_Manager_Search", alter: "ابحث بالاسم أو البريد أو الدور…"), text: $query)
                        .font(AdminType.body)
                        .disableAutocorrection(true)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                    }
                }
                .padding(12)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, AdminSpacing.screenMargin)

                if state.isLoadingManagers {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(Language.get("Branches_Manager_Loading", alter: "جارٍ تحميل قائمة الموظفين النشطين…"))
                            .font(AdminType.subheadline)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let err = state.managerLoadError {
                    VStack(spacing: 10) {
                        Text(err)
                            .font(AdminType.subheadline)
                            .foregroundColor(Color(uiColor: .ppError))
                            .multilineTextAlignment(.center)
                        Button(Language.get("Branches_Retry", alter: "حاول مرة أخرى")) {
                            state.loadManagerDirectoryIfNeeded(force: true)
                        }
                        .font(AdminType.subheadlineBold)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filtered.isEmpty {
                    Text(Language.get("Branches_Manager_Empty", alter: "لا يوجد موظفون نشطون مطابقون."))
                        .font(AdminType.subheadline)
                        .foregroundColor(AdminSurface.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            if !state.managerId.isEmpty {
                                Button {
                                    state.clearManager()
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "person.crop.circle.badge.xmark")
                                            .foregroundColor(Color(uiColor: .ppError))
                                        Text(Language.get("Branches_Manager_Clear", alter: "إزالة تعيين المدير"))
                                            .font(AdminType.subheadlineBold)
                                            .foregroundColor(Color(uiColor: .ppError))
                                        Spacer()
                                    }
                                    .padding(14)
                                    .background(Color(uiColor: .ppError).opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(BranchPressStyle())
                            }

                            ForEach(filtered) { option in
                                let isSelected = option.uid == state.managerId
                                Button {
                                    state.selectManager(option)
                                } label: {
                                    HStack(spacing: 12) {
                                        ZStack {
                                            Circle()
                                                .fill(isSelected ? AdminSurface.primary : AdminSurface.primary.opacity(0.12))
                                                .frame(width: 40, height: 40)
                                            Image(systemName: "person.fill")
                                                .foregroundColor(isSelected ? .white : AdminSurface.primary)
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(option.displayName)
                                                .font(AdminType.bodyBold)
                                                .foregroundColor(AdminSurface.primaryText)
                                            HStack(spacing: 6) {
                                                Text(option.role)
                                                    .font(AdminType.caption2Bold)
                                                    .foregroundColor(AdminSurface.primary)
                                                if !option.email.isEmpty {
                                                    Text("· \(PPBranchFormatters.bidiIsolated(option.email))")
                                                        .font(AdminType.caption2)
                                                        .foregroundColor(AdminSurface.secondaryText)
                                                        .lineLimit(1)
                                                }
                                            }
                                        }
                                        Spacer()
                                        if isSelected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundColor(AdminSurface.primary)
                                        }
                                    }
                                    .padding(12)
                                    .background(
                                        isSelected ? AdminSurface.primary.opacity(0.08) : AdminSurface.surface,
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(isSelected ? AdminSurface.primary : AdminSurface.borderSubtle, lineWidth: isSelected ? 1.2 : 0.7)
                                    )
                                }
                                .buttonStyle(BranchPressStyle())
                            }
                        }
                        .padding(.horizontal, AdminSpacing.screenMargin)
                        .padding(.bottom, 24)
                    }
                }
            }
            .padding(.top, 12)
            .background(AdminSurface.background.ignoresSafeArea())
            .navigationTitle(Language.get("Branches_Manager_Title", alter: "مدير الفرع المسؤول"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Language.get("Cancel", alter: "إلغاء")) { dismiss() }
                }
            }
        }
        .onAppear {
            state.loadManagerDirectoryIfNeeded()
        }
    }
}

// MARK: - Mini Map Preview Component

public struct BranchMiniMapPreview: UIViewRepresentable {
    let coordinate: CLLocationCoordinate2D

    public func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.isScrollEnabled = false
        mapView.isZoomEnabled = false
        mapView.isUserInteractionEnabled = false
        mapView.mapType = .standard

        let region = MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)
        )
        mapView.setRegion(region, animated: false)

        let annotation = MKPointAnnotation()
        annotation.coordinate = coordinate
        mapView.addAnnotation(annotation)
        return mapView
    }

    public func updateUIView(_ uiView: MKMapView, context: Context) {
        if abs(uiView.centerCoordinate.latitude - coordinate.latitude) > 0.00001 ||
            abs(uiView.centerCoordinate.longitude - coordinate.longitude) > 0.00001 {
            let region = MKCoordinateRegion(
                center: coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.005, longitudeDelta: 0.005)
            )
            uiView.setRegion(region, animated: true)
            uiView.removeAnnotations(uiView.annotations)
            let annotation = MKPointAnnotation()
            annotation.coordinate = coordinate
            uiView.addAnnotation(annotation)
        }
    }
}

// MARK: - Hero Branch Identity Card

struct BranchHeroIdentityCard: View {
    @ObservedObject var state: BranchEditorState

    var body: some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [AdminSurface.primary, AdminSurface.primaryPressed],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 56, height: 56)
                            .shadow(color: AdminSurface.primary.opacity(0.28), radius: 8, y: 4)

                        Image(systemName: state.isDefault ? "building.columns.fill" : "building.2.fill")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(.white)
                    }
                    .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(state.effectiveDisplayName)
                            .font(AdminType.title3Bold)
                            .foregroundColor(AdminSurface.primaryText)
                            .lineLimit(2)

                        Text(state.effectiveSubtitle)
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(state.isActive ? AdminSurface.emerald : AdminSurface.amber)
                                    .frame(width: 6, height: 6)
                                Text(state.isActive ? Language.get("Active", alter: "نشط") : Language.get("Branches_Filter_Inactive", alter: "غير نشط"))
                                    .font(AdminType.caption2Bold)
                                    .foregroundColor(state.isActive ? AdminSurface.emerald : AdminSurface.amber)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(AdminSurface.control, in: Capsule())

                            Text(state.stockMode == .branch ? Language.get("Branches_Stock_Shared", alter: "مشترك") : Language.get("Branches_Stock_Separate", alter: "منفصل"))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(AdminSurface.secondaryText)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(AdminSurface.control, in: Capsule())

                            if state.hasCoordinates {
                                HStack(spacing: 3) {
                                    Image(systemName: "box.truck.fill")
                                        .font(.system(size: 8))
                                    Text(Language.get("Branches_Pickup_Verified", alter: "استلام"))
                                        .font(AdminType.caption2Bold)
                                }
                                .foregroundColor(AdminSurface.emerald)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(AdminSurface.emerald.opacity(0.12), in: Capsule())
                            }
                        }
                    }

                    Spacer(minLength: 0)
                }

                // Compact 5-Pillar Readiness Strip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(state.readinessPillars) { pillar in
                            HStack(spacing: 4) {
                                Image(systemName: pillar.isComplete ? "checkmark.circle.fill" : "circle.dashed")
                                    .font(.system(size: 10, weight: .bold))
                                Text(pillar.title)
                                    .font(AdminType.caption2Bold)
                            }
                            .foregroundColor(pillar.isComplete ? AdminSurface.emerald : AdminSurface.secondaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                (pillar.isComplete ? AdminSurface.emerald.opacity(0.10) : AdminSurface.control),
                                in: Capsule()
                            )
                        }
                    }
                }
            }
            .padding(AdminSpacing.cardPadding)
        }
    }
}

// MARK: - Inventory Topology Card

struct BranchInventoryTopologyCard: View {
    @ObservedObject var state: BranchEditorState

    var body: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_Stock_Mode", alter: "نوع المخزون"),
                icon: "square.stack.3d.up.fill"
            )

            AdminCard {
                VStack(spacing: 12) {
                    stockModeOption(
                        mode: .branch,
                        title: Language.get("Branches_SharedTitle", alter: "مخزون موحد للفرع (Shared)"),
                        desc: Language.get("Branches_SharedDesc", alter: "جميع وكلاء وموظفي الفرع يتشاركون نفس رصيد المنتجات والسلع المتاحة."),
                        icon: "building.2.fill"
                    )

                    Divider()

                    stockModeOption(
                        mode: .perAgent,
                        title: Language.get("Branches_PerAgentTitle", alter: "مخزون مستقل للوكيل (Per Agent)"),
                        desc: Language.get("Branches_PerAgentDesc", alter: "كل وكيل يدير عهدته ومخزونه المنفصل داخل نطاق الفرع بشكل مستقل."),
                        icon: "person.2.badge.gearshape.fill"
                    )
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }

    private func stockModeOption(mode: PPBranchStockMode, title: String, desc: String, icon: String) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(AdminAnimation.standard) {
                state.stockMode = mode
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(state.stockMode == mode ? AdminSurface.primary.opacity(0.15) : AdminSurface.control)
                        .frame(width: 38, height: 38)
                    Image(systemName: icon)
                        .font(.system(size: 16))
                        .foregroundColor(state.stockMode == mode ? AdminSurface.primary : AdminSurface.secondaryText)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(AdminType.bodyBold)
                        .foregroundColor(AdminSurface.primaryText)
                    Text(desc)
                        .font(AdminType.caption1)
                        .foregroundColor(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                ZStack {
                    Circle()
                        .stroke(state.stockMode == mode ? AdminSurface.primary : AdminSurface.borderSubtle, lineWidth: 2)
                        .frame(width: 22, height: 22)
                    if state.stockMode == mode {
                        Circle()
                            .fill(AdminSurface.primary)
                            .frame(width: 12, height: 12)
                    }
                }
                .padding(.top, 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(state.stockMode == mode ? [.isSelected] : [])
    }
}

// MARK: - Operational Toggles Card

struct BranchOperationalTogglesCard: View {
    @ObservedObject var state: BranchEditorState

    var body: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_Settings", alter: "الإعدادات"),
                icon: "slider.horizontal.3"
            )

            AdminCard {
                VStack(spacing: AdminSpacing.md) {
                    Toggle(isOn: $state.isActive) {
                        HStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(state.isActive ? AdminSurface.emerald.opacity(0.15) : AdminSurface.amber.opacity(0.15))
                                    .frame(width: 36, height: 36)
                                Image(systemName: state.isActive ? "checkmark.circle.fill" : "pause.circle.fill")
                                    .font(AdminType.caption1)
                                    .foregroundColor(state.isActive ? AdminSurface.emerald : AdminSurface.amber)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text(Language.get("Branches_Activate", alter: "تفعيل"))
                                    .font(AdminType.bodyBold)
                                    .foregroundColor(AdminSurface.primaryText)
                                Text(Language.get("Branches_Active_Help", alter: "يتيح للفرع استقبال عمليات البيع والطلبات وحركات المخزون."))
                                    .font(AdminType.caption1)
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .tint(AdminSurface.emerald)

                    Divider()

                    Toggle(isOn: $state.isDefault) {
                        HStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(Color(uiColor: .ppWarning).opacity(0.15))
                                    .frame(width: 36, height: 36)
                                Image(systemName: "crown.fill")
                                    .font(AdminType.caption1)
                                    .foregroundColor(Color(uiColor: .ppWarning))
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text(Language.get("Branches_Default_Label", alter: "تعيين كفرع افتراضي"))
                                    .font(AdminType.bodyBold)
                                    .foregroundColor(AdminSurface.primaryText)
                                Text(Language.get("Branches_Default_Help", alter: "الفرع الذي يُختار تلقائياً للعمليات والتقارير عند فتح النظام."))
                                    .font(AdminType.caption1)
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .tint(Color(uiColor: .ppWarning))

                    Divider()

                    Toggle(isOn: $state.isConsumerAppStock) {
                        HStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(AdminSurface.primary.opacity(0.15))
                                    .frame(width: 36, height: 36)
                                Image(systemName: "iphone.badge.play")
                                    .font(AdminType.caption1)
                                    .foregroundColor(AdminSurface.primary)
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                Text(Language.get("Branches_UserAppStock_Label", alter: "مخزون تطبيق المستخدمين (iOS)"))
                                    .font(AdminType.bodyBold)
                                    .foregroundColor(AdminSurface.primaryText)
                                Text(Language.get("Branches_UserAppStock_Help", alter: "اعتماد مخزون هذا الفرع كمخزون متاح للمستخدمين في تطبيق Pure Pets للعملاء."))
                                    .font(AdminType.caption1)
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .tint(AdminSurface.primary)
                    .disabled(state.originalBranch?.isConsumerAppStock == true ||
                        PPStaffAuth.shared().cachedCurrentStaff?.hasGlobalScope() != true ||
                        PPStaffAuth.shared().cachedCurrentStaff?.hasPermission(kStaffPermStockManage) != true)
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }
}

// MARK: - Enterprise Compliance, Hours & Manager Card

struct BranchEnterpriseDataCard: View {
    @ObservedObject var state: BranchEditorState

    private var hourPresets: [String] {
        [
            Language.get("Branches_Hours_Preset_Standard", alter: "09:00 - 22:00"),
            Language.get("Branches_Hours_Preset_Extended", alter: "08:00 - 23:00"),
            Language.get("Branches_Hours_Preset_247", alter: "24/7")
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            HStack {
                BranchSectionHeader(
                    title: Language.get("Branches_EnterpriseSection", alter: "بيانات الامتثال والسجل التجاري"),
                    icon: "doc.text.badge.plus"
                )
                Spacer()
                Button {
                    withAnimation(AdminAnimation.standard) {
                        state.showEnterpriseFields.toggle()
                    }
                } label: {
                    Image(systemName: state.showEnterpriseFields ? "chevron.up.circle.fill" : "chevron.down.circle.fill")
                        .font(AdminType.headline)
                        .foregroundColor(AdminSurface.secondaryText)
                        .frame(width: 36, height: 36)
                }
            }

            if state.showEnterpriseFields {
                AdminCard {
                    VStack(spacing: AdminSpacing.md) {
                        // Branch Manager Picker Row
                        VStack(alignment: .leading, spacing: 6) {
                            Text(Language.get("Branches_Manager_Title", alter: "مدير الفرع المسؤول"))
                                .font(AdminType.caption1Bold)
                                .foregroundColor(AdminSurface.secondaryText)

                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                state.isPickingManager = true
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "person.badge.key.fill")
                                        .font(AdminType.body)
                                        .foregroundColor(AdminSurface.primary)
                                        .frame(width: 20)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(state.displayedManagerLabel)
                                            .font(state.managerId.isEmpty ? AdminType.body : AdminType.bodyBold)
                                            .foregroundColor(state.managerId.isEmpty ? AdminSurface.secondaryText : AdminSurface.primaryText)
                                        if state.managerId.isEmpty {
                                            Text(Language.get("Branches_Manager_Select", alter: "اختيار مدير من الموظفين"))
                                                .font(AdminType.caption2)
                                                .foregroundColor(AdminSurface.primary)
                                        }
                                    }

                                    Spacer()

                                    Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                                        .font(AdminType.caption1Bold)
                                        .foregroundColor(AdminSurface.secondaryText)
                                }
                                .padding(12)
                                .frame(minHeight: 48)
                                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous))
                            }
                            .buttonStyle(BranchPressStyle())
                            .accessibilityIdentifier("branchEditor.managerPicker")
                        }

                        Divider()

                        BranchInputField(
                            title: Language.get("Branches_CRNumber", alter: "السجل التجاري (CR)"),
                            placeholder: Language.get("Branches_CRNumber_Placeholder", alter: "مثال: 12345/6"),
                            text: $state.crNumber,
                            icon: "building.2.crop.circle",
                            isLTRValue: true
                        )

                        Divider()

                        BranchInputField(
                            title: Language.get("Branches_TaxNumber", alter: "الرقم الضريبي (TIN)"),
                            placeholder: Language.get("Branches_TaxNumber_Placeholder", alter: "مثال: QA-TIN-98765"),
                            text: $state.taxNumber,
                            icon: "percent",
                            isLTRValue: true
                        )

                        Divider()

                        VStack(alignment: .leading, spacing: 8) {
                            BranchInputField(
                                title: Language.get("Branches_OperatingHours", alter: "ساعات العمل التشغيلية"),
                                placeholder: Language.get("Branches_OperatingHours_Placeholder", alter: "مثال: 08:00 - 22:00"),
                                text: $state.operatingHours,
                                icon: "clock.fill",
                                isLTRValue: true
                            )

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(hourPresets, id: \.self) { preset in
                                        Button {
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            state.operatingHours = preset
                                        } label: {
                                            Text(PPBranchFormatters.bidiIsolated(preset))
                                                .font(AdminType.caption2Bold)
                                                .foregroundColor(state.operatingHours == preset ? .white : AdminSurface.primary)
                                                .padding(.horizontal, 10)
                                                .padding(.vertical, 6)
                                                .background(
                                                    state.operatingHours == preset ? AdminSurface.primary : AdminSurface.primary.opacity(0.10),
                                                    in: Capsule()
                                                )
                                        }
                                        .buttonStyle(BranchPressStyle())
                                    }
                                }
                            }
                        }
                    }
                    .padding(AdminSpacing.cardPadding)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

// MARK: - Audit & Revision Telemetry Card

struct BranchAuditTelemetryCard: View {
    @ObservedObject var state: BranchEditorState

    var body: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            BranchSectionHeader(
                title: Language.get("Branches_AuditSection", alter: "سجل الحوكمة والتدقيق"),
                icon: "shield.checkered"
            )

            AdminCard {
                VStack(spacing: 10) {
                    if let docID = state.persistedBranchID, !docID.isEmpty {
                        HStack {
                            Text(Language.get("Branches_DocID", alter: "معرّف الوثيقة"))
                                .font(AdminType.caption1)
                                .foregroundColor(AdminSurface.secondaryText)
                            Spacer()
                            Text(PPBranchFormatters.bidiIsolated(docID))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(AdminSurface.primary)
                                .lineLimit(1)
                            Button {
                                state.copyToClipboard(text: docID, label: Language.get("Copied", alter: "تم النسخ"))
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(AdminType.caption2)
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .frame(width: 28, height: 28)
                            }
                            .accessibilityLabel(Language.get("Copy", alter: "نسخ"))
                        }
                        Divider()
                    }

                    HStack {
                        Text(Language.get("Branches_AuditSection", alter: "الإصدار"))
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                        Spacer()
                        Text(String(
                            format: Language.get("Branches_Revision_Format", alter: "الإصدار #%ld · المخطط V%ld"),
                            state.currentRevision,
                            max(2, state.originalBranch?.schemaVersion ?? 2)
                        ))
                        .font(AdminType.caption2Bold)
                        .foregroundColor(AdminSurface.primaryText)
                    }

                    Divider()

                    HStack {
                        Text(Language.get("Branches_CreatedAt", alter: "تاريخ الإنشاء"))
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                        Spacer()
                        Text(PPBranchFormatters.mediumDateTime(state.originalBranch?.createdAt))
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.primaryText)
                    }

                    Divider()

                    HStack {
                        Text(Language.get("Branches_UpdatedAt", alter: "آخر تحديث"))
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                        Spacer()
                        Text(PPBranchFormatters.mediumDateTime(state.originalBranch?.updatedAt))
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.primaryText)
                    }

                    if let createdBy = state.originalBranch?.createdBy, !createdBy.isEmpty {
                        Divider()
                        HStack {
                            Text(Language.get("Branches_CreatedBy", alter: "أنشئ بواسطة"))
                                .font(AdminType.caption1)
                                .foregroundColor(AdminSurface.secondaryText)
                            Spacer()
                            Text(PPBranchFormatters.bidiIsolated(createdBy))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(AdminSurface.secondaryText)
                                .lineLimit(1)
                        }
                    }

                    if let updatedBy = state.originalBranch?.updatedBy, !updatedBy.isEmpty {
                        Divider()
                        HStack {
                            Text(Language.get("Branches_UpdatedBy", alter: "آخر تعديل بواسطة"))
                                .font(AdminType.caption1)
                                .foregroundColor(AdminSurface.secondaryText)
                            Spacer()
                            Text(PPBranchFormatters.bidiIsolated(updatedBy))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(AdminSurface.secondaryText)
                                .lineLimit(1)
                        }
                    }
                }
                .padding(AdminSpacing.cardPadding)
            }
        }
    }
}

// MARK: - Shared Atomic Inputs & Components

struct BranchInputField: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    let icon: String
    var keyboard: UIKeyboardType = .default
    var isLTRValue: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(AdminType.caption1Bold)
                .foregroundColor(AdminSurface.secondaryText)

            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(AdminType.body)
                    .foregroundColor(AdminSurface.primary)
                    .frame(width: 20)

                TextField(placeholder, text: $text)
                    .font(AdminType.body)
                    .foregroundColor(AdminSurface.primaryText)
                    .keyboardType(keyboard)
                    .textInputAutocapitalization(keyboard == .emailAddress ? .never : .sentences)
                    .disableAutocorrection(true)
                    .environment(\.layoutDirection, isLTRValue ? .leftToRight : (Language.isRTL() ? .rightToLeft : .leftToRight))

                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                            .frame(width: 28, height: 28)
                    }
                    .accessibilityLabel(Language.get("Clear", alter: "مسح"))
                }
            }
            .padding(12)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous))
        }
    }
}

struct BranchSectionHeader: View {
    let title: String
    let icon: String
    var tint: Color = AdminSurface.primary

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(AdminType.caption1Bold)
                .foregroundColor(tint)
            Text(title)
                .font(AdminType.caption1Bold)
                .foregroundColor(AdminSurface.primaryText)
        }
        .accessibilityAddTraits(.isHeader)
    }
}

struct BranchActionableErrorBanner: View {
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundColor(Color(uiColor: .ppError))
                .font(AdminType.headline)

            Text(message)
                .font(AdminType.footnoteBold)
                .foregroundColor(Color(uiColor: .ppError))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Color(uiColor: .ppError).opacity(0.10), in: RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.medium, style: .continuous)
                .stroke(Color(uiColor: .ppError).opacity(0.25), lineWidth: 1)
        )
    }
}

struct BranchToastBanner: View {
    let message: String
    let isError: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .foregroundColor(isError ? Color(uiColor: .ppError) : AdminSurface.emerald)
                .font(AdminType.headline)

            Text(message)
                .font(AdminType.footnoteBold)
                .foregroundColor(AdminSurface.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isError ? Color(uiColor: .ppError).opacity(0.3) : AdminSurface.emerald.opacity(0.3), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }
}

struct BranchPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(reduceMotion ? nil : AdminAnimation.fast, value: configuration.isPressed)
    }
}
