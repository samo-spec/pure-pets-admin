import SwiftUI
import FirebaseFirestore
import UIKit
import MapKit
import CoreLocation

extension PPDeliveryManifestItem: @unchecked Sendable {}
extension PPDeliveryRequestRecord: @unchecked Sendable {}
extension PPDeliveryDriverRecord: @unchecked Sendable {}
extension PPDeliveryCompanyMemberRecord: @unchecked Sendable {}
extension PPDeliveryExceptionRecord: @unchecked Sendable {}
extension PPDeliveryAllowedAction: @unchecked Sendable {}
extension PPDeliveryCommandCenterSnapshot: @unchecked Sendable {}
extension PPDeliveryDossierSnapshot: @unchecked Sendable {}
extension PPDeliveryCommandResult: @unchecked Sendable {}

private func deliveryText(_ key: String) -> String {
    Language.get(key, alter: nil)
}

private func deliveryFormat(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: deliveryText(key),
           locale: Locale(identifier: Language.currentLanguageCode()),
           arguments: arguments)
}

private func deliveryDictionary(_ value: Any?) -> [String: Any] {
    if let value = value as? [String: Any] { return value }
    if let value = value as? [AnyHashable: Any] {
        return value.reduce(into: [:]) { result, element in
            if let key = element.key as? String { result[key] = element.value }
        }
    }
    if let value = value as? NSDictionary {
        return value.reduce(into: [:]) { result, element in
            if let key = element.key as? String { result[key] = element.value }
        }
    }
    return [:]
}

private func deliveryInteger(_ dictionary: [String: Any], _ key: String) -> Int {
    (dictionary[key] as? NSNumber)?.intValue ?? 0
}

private func deliveryDate(_ value: Any?) -> Date? {
    if let date = value as? Date { return date }
    if let timestamp = value as? Timestamp { return timestamp.dateValue() }
    if let raw = value as? [String: Any],
       let seconds = (raw["seconds"] ?? raw["_seconds"]) as? NSNumber {
        let rawNanos = raw["nanoseconds"] ?? raw["_nanoseconds"] ?? NSNumber(value: 0)
        guard let nanos = rawNanos as? NSNumber else { return nil }
        let secondsValue = seconds.doubleValue
        let nanosValue = nanos.doubleValue
        guard secondsValue.isFinite, nanosValue.isFinite,
              (-62_135_596_800...253_402_300_799).contains(secondsValue),
              (0..<1_000_000_000).contains(nanosValue) else { return nil }
        return Date(timeIntervalSince1970: secondsValue + nanosValue / 1_000_000_000)
    }
    guard let raw = value as? String else { return nil }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = formatter.date(from: raw) { return date }
    formatter.formatOptions = [.withInternetDateTime]
    return formatter.date(from: raw)
}

private func deliveryNumber(_ value: Int) -> String {
    value.formatted(.number.locale(Locale(identifier: Language.currentLanguageCode())))
}

private func deliveryReference(_ record: PPDeliveryRequestRecord) -> String {
    let reference = record.orderNumber.isEmpty
        ? (record.orderID.isEmpty ? record.requestID : record.orderID)
        : record.orderNumber
    // Isolate technical text without reversing the surrounding Arabic layout.
    return "\u{2066}\(reference)\u{2069}"
}

private func deliveryDateText(_ value: Any?) -> String {
    guard let date = deliveryDate(value) else { return deliveryText("Delivery_Not_Available") }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: Language.currentLanguageCode())
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter.string(from: date)
}

private func deliveryEnumText(_ value: String) -> String {
    guard !value.isEmpty else { return deliveryText("Delivery_Not_Available") }
    let key = "Delivery_Value_\(value.uppercased())"
    let localized = deliveryText(key)
    return localized == key ? value.replacingOccurrences(of: "_", with: " ") : localized
}

private func deliveryStatusBadge(_ status: String) -> AdminStatusBadge.Status {
    switch status.lowercased() {
    case "completed", "delivered": return .success
    case "cancelled", "rejected", "failed", "expired", "returned": return .error
    case "assigned_to_driver", "assigned", "accepted_by_company", "accepted": return .info
    case "picked_up", "in_transit", "offered", "pending": return .warning
    default: return .neutral
    }
}

private func deliveryStatusColor(_ status: String) -> Color {
    switch status.lowercased() {
    case "completed", "delivered": return AdminSurface.emerald
    case "accepted_by_company", "accepted", "assigned_to_driver", "assigned": return Color(uiColor: .ppInfo)
    case "picked_up", "in_transit", "offered", "pending": return AdminSurface.amber
    case "cancelled", "rejected", "failed", "expired", "returned": return AdminSurface.crimson
    default: return AdminSurface.primary
    }
}

private func deliveryStatusText(_ status: String) -> String {
    switch status.lowercased() {
    case "pending": return deliveryText("Delivery_Status_Pending")
    case "offered": return deliveryText("Delivery_Status_Offered")
    case "accepted_by_company", "accepted": return deliveryText("Delivery_Status_Accepted")
    case "assigned_to_driver", "assigned": return deliveryText("Delivery_Status_Assigned")
    case "picked_up": return deliveryText("Delivery_Status_PickedUp")
    case "in_transit": return deliveryText("Delivery_Status_InTransit")
    case "delivered": return deliveryText("Delivery_Status_Delivered")
    case "completed": return deliveryText("Delivery_Status_Completed")
    case "cancelled": return deliveryText("Delivery_Status_Cancelled")
    case "rejected": return deliveryText("Delivery_Status_Rejected")
    case "failed": return deliveryText("Delivery_Status_Failed")
    case "expired": return deliveryText("Delivery_Status_Expired")
    case "returned": return deliveryText("Delivery_Dossier_Status_Returned")
    default: return deliveryText("Delivery_Status_Unknown")
    }
}

private func deliveryAddressTitle(_ raw: Any?) -> String? {
    let address = deliveryDictionary(raw)
    if let branchName = address["branchName"] as? [String: Any] {
        let primary = Language.isRTL() ? (branchName["ar"] as? String) : (branchName["en"] as? String)
        let secondary = Language.isRTL() ? (branchName["en"] as? String) : (branchName["ar"] as? String)
        if let text = primary?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
        if let text = secondary?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
    }
    if let plainBranch = (address["branchName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !plainBranch.isEmpty {
        return plainBranch
    }
    if let label = (address["locationName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
        return label
    }
    return nil
}

private func deliveryAddressBluePlate(_ raw: Any?) -> String? {
    let address = deliveryDictionary(raw)
    func clean(_ key: String) -> String {
        if let str = address[key] as? String { return str.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let num = address[key] as? NSNumber { return num.stringValue }
        return ""
    }
    let zone = clean("zoneNumber")
    let street = clean("streetNumber").isEmpty ? clean("streetName") : clean("streetNumber")
    let building = clean("buildingNumber")
    guard !zone.isEmpty || !street.isEmpty || !building.isEmpty else { return nil }
    return deliveryFormat("Delivery_Dossier_BluePlate_Format",
                          zone.isEmpty ? "—" : zone,
                          street.isEmpty ? "—" : street,
                          building.isEmpty ? "—" : building)
}

private func deliveryAddressCoordinate(_ raw: Any?) -> CLLocationCoordinate2D? {
    let address = deliveryDictionary(raw)
    func numeric(_ keys: [String]) -> Double? {
        for key in keys {
            if let num = address[key] as? NSNumber { return num.doubleValue }
            if let str = address[key] as? String, let val = Double(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return val
            }
        }
        return nil
    }
    guard let lat = numeric(["latitude", "lat"]),
          let lng = numeric(["longitude", "lng", "lon"]),
          lat.isFinite, lng.isFinite,
          abs(lat) <= 90, abs(lng) <= 180,
          !(abs(lat) < 0.0001 && abs(lng) < 0.0001) else {
        return nil
    }
    return CLLocationCoordinate2D(latitude: lat, longitude: lng)
}

private func deliveryAddressText(_ raw: Any?) -> String {
    let address = deliveryDictionary(raw)
    // Prefer canonical pre-formatted address strings first to avoid duplicating street/area/city.
    for primaryKey in ["formattedAddress", "fullAddress", "address"] {
        if let value = (address[primaryKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !value.isEmpty {
            return value
        }
    }
    let componentKeys = ["addressLine1", "line1", "streetName", "street", "area", "city", "country"]
    var values: [String] = []
    for key in componentKeys {
        guard let value = address[key] as? String else { continue }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && !values.contains(trimmed) { values.append(trimmed) }
    }
    if !values.isEmpty {
        return values.joined(separator: " · ")
    }
    if let bluePlate = deliveryAddressBluePlate(raw) {
        return bluePlate
    }
    if let title = deliveryAddressTitle(raw) {
        return title
    }
    return deliveryText("Delivery_Not_Available")
}

private func deliveryMoneyText(_ amount: NSNumber?, currency: String = "QAR") -> String {
    guard let amount else { return deliveryText("Delivery_Not_Available") }
    let resolvedCurrency = currency.trimmingCharacters(in: .whitespacesAndNewlines)
    let code = resolvedCurrency.isEmpty ? "QAR" : resolvedCurrency.uppercased()
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.minimumFractionDigits = 2
    formatter.maximumFractionDigits = 2
    formatter.locale = Locale(identifier: Language.currentLanguageCode())
    let value = formatter.string(from: amount) ?? amount.stringValue
    let currencyText = code == "QAR" ? Language.get("QAR", alter: "ر.ق") : code
    return "\(value) \(currencyText)"
}

private func deliveryCurrencyText(_ amount: NSNumber?, currency: String = "QAR") -> String {
    guard let amount else { return deliveryText("Delivery_Not_Available") }
    if amount.doubleValue == 0.0 {
        return deliveryText("PaymentMgmt_Settings_FreeDelivery_Badge")
    }
    return deliveryMoneyText(amount, currency: currency)
}

private func deliveryCurrencyCode(for record: PPDeliveryRequestRecord) -> String {
    if !record.currency.isEmpty {
        return record.currency
    }
    if let codCurrency = record.cod["currency"] as? String, !codCurrency.isEmpty {
        return codCurrency
    }
    return "QAR"
}

// An assignment-enabled account is not automatically an available driver.
private func driverCanReceiveOffers(_ driver: PPDeliveryDriverRecord,
                                    member: PPDeliveryCompanyMemberRecord?) -> Bool {
    let presenceOnline = driver.presence.uppercased() == "ONLINE"
    let shift = driver.shiftStatus.uppercased()
    return driver.accountStatus.uppercased() == "ACTIVE"
        && driver.eligible
        && driver.canReceiveAssignments
        && (member?.available ?? true)
        && presenceOnline
        && (member?.online ?? presenceOnline)
        && shift != "BREAK" && shift != "OFF_SHIFT"
}

private func driverBlockerText(_ driver: PPDeliveryDriverRecord,
                               member: PPDeliveryCompanyMemberRecord?) -> String {
    if driver.accountStatus.uppercased() != "ACTIVE" { return deliveryText("Driver_Dispatcher_Account_Blocked") }
    if !driver.canReceiveAssignments { return deliveryText("Driver_Dispatcher_Assignments_Paused") }
    if driver.presence.uppercased() != "ONLINE" || member?.online == false { return deliveryText("Driver_Dispatcher_Offline") }
    if driver.shiftStatus.uppercased() == "BREAK" { return deliveryText("Driver_Shift_Break") }
    if driver.shiftStatus.uppercased() == "OFF_SHIFT" { return deliveryText("Driver_Shift_Off") }
    if !driver.eligibilityReasonCodes.isEmpty {
        return driver.eligibilityReasonCodes.map(deliveryEnumText).joined(separator: " · ")
    }
    return deliveryText("Driver_Dispatcher_Check_Eligibility")
}

private struct DeliveryIncident: Identifiable {
    let id = UUID()
    let domainCode: String
    let stateKey: String
    let causeKey: String
    let impactKey: String
    let recoveryKey: String

    static func classify(_ error: NSError) -> DeliveryIncident {
        let code = PPDeliveryService.domainCode(for: error)
        switch code {
        case "DELIVERY_COMPANY_NOT_CONFIGURED":
            return DeliveryIncident(domainCode: code,
                                    stateKey: "Delivery_Error_State_Configuration",
                                    causeKey: "Delivery_Error_Cause_Company_Not_Configured",
                                    impactKey: "Delivery_Error_Impact_Dispatch_Blocked",
                                    recoveryKey: "Delivery_Error_Recovery_Configure_Carrier")
        case "DELIVERY_COMPANY_NOT_FOUND":
            return DeliveryIncident(domainCode: code,
                                    stateKey: "Delivery_Error_State_Carrier_Missing",
                                    causeKey: "Delivery_Error_Cause_Company_Not_Found",
                                    impactKey: "Delivery_Error_Impact_Carrier_Unavailable",
                                    recoveryKey: "Delivery_Error_Recovery_Refresh_Carrier")
        case "DELIVERY_REQUEST_NOT_FOUND":
            return DeliveryIncident(domainCode: code,
                                    stateKey: "Delivery_Error_State_Request_Missing",
                                    causeKey: "Delivery_Error_Cause_Request_Not_Found",
                                    impactKey: "Delivery_Error_Impact_Command_Not_Applied",
                                    recoveryKey: "Delivery_Error_Recovery_Return_Queue")
        case "DELIVERY_DRIVER_NOT_FOUND", "DELIVERY_DRIVER_NOT_ELIGIBLE", "DELIVERY_CAPACITY_EXCEEDED", "DELIVERY_LOCATION_STALE":
            return DeliveryIncident(domainCode: code,
                                    stateKey: "Delivery_Error_State_Assignment_Blocked",
                                    causeKey: "Delivery_Error_Cause_Driver_Eligibility",
                                    impactKey: "Delivery_Error_Impact_Assignment_Blocked",
                                    recoveryKey: "Delivery_Error_Recovery_Review_Driver")
        case "DELIVERY_PERMISSION_DENIED":
            return DeliveryIncident(domainCode: code,
                                    stateKey: "Delivery_Error_State_Access_Denied",
                                    causeKey: "Delivery_Error_Cause_Permission",
                                    impactKey: "Delivery_Error_Impact_Action_Unavailable",
                                    recoveryKey: "Delivery_Error_Recovery_Request_Access")
        case "DELIVERY_STATE_CONFLICT":
            return DeliveryIncident(domainCode: code,
                                    stateKey: "Delivery_Error_State_Changed",
                                    causeKey: "Delivery_Error_Cause_Stale_Action",
                                    impactKey: "Delivery_Error_Impact_Command_Not_Applied",
                                    recoveryKey: "Delivery_Error_Recovery_Refresh_Dossier")
        case "DELIVERY_AUTHORITY_MISMATCH":
            return DeliveryIncident(domainCode: code,
                                    stateKey: "Delivery_Error_State_Authority_Mismatch",
                                    causeKey: "Delivery_Error_Cause_Fulfillment_Authority",
                                    impactKey: "Delivery_Error_Impact_Command_Not_Applied",
                                    recoveryKey: "Delivery_Error_Recovery_Open_Fulfillment")
        case "DELIVERY_COD_MISMATCH":
            return DeliveryIncident(domainCode: code,
                                    stateKey: "Delivery_Error_State_COD_Attention",
                                    causeKey: "Delivery_Error_Cause_COD_Mismatch",
                                    impactKey: "Delivery_Error_Impact_Reconciliation_Blocked",
                                    recoveryKey: "Delivery_Error_Recovery_Verify_Custody")
        case "DELIVERY_POD_REQUIRED":
            return DeliveryIncident(domainCode: code,
                                    stateKey: "Delivery_Error_State_POD_Incomplete",
                                    causeKey: "Delivery_Error_Cause_POD_Required",
                                    impactKey: "Delivery_Error_Impact_Completion_Blocked",
                                    recoveryKey: "Delivery_Error_Recovery_Collect_POD")
        default:
            // A generic Firebase/HTTP not-found intentionally lands here. It is
            // infrastructure state, not evidence that the carrier is missing.
            return DeliveryIncident(domainCode: "DELIVERY_SERVICE_UNAVAILABLE",
                                    stateKey: "Delivery_Error_State_Service_Unavailable",
                                    causeKey: "Delivery_Error_Cause_Service",
                                    impactKey: "Delivery_Error_Impact_Data_Unavailable",
                                    recoveryKey: "Delivery_Error_Recovery_Retry")
        }
    }
}

private enum DeliveryAdminTab: String, CaseIterable, Identifiable {
    case newRequests
    case accepted
    case assigned
    case inProgress
    case delivered
    case completed
    case closed
    case drivers
    case overview
    case exceptions
    case cod
    case pod

    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .newRequests: return "DeliveryCompany_Tab_New"
        case .accepted: return "DeliveryCompany_Tab_Accepted"
        case .assigned: return "DeliveryCompany_Tab_Assigned"
        case .inProgress: return "DeliveryCompany_Tab_InProgress"
        case .delivered: return "DeliveryCompany_Tab_Delivered"
        case .completed: return "DeliveryCompany_Tab_Completed"
        case .closed: return "DeliveryCompany_Tab_Closed"
        case .drivers: return "DeliveryCompany_Tab_Members"
        case .overview: return "Delivery_Tab_Overview"
        case .exceptions: return "Delivery_Tab_Exceptions"
        case .cod: return "Delivery_Tab_COD"
        case .pod: return "Delivery_Tab_POD"
        }
    }

    var isDeliveryFilter: Bool {
        switch self {
        case .newRequests, .accepted, .assigned, .inProgress, .delivered, .completed, .closed:
            return true
        default:
            return false
        }
    }

    var symbol: String {
        switch self {
        case .newRequests: return "tray"
        case .accepted: return "checkmark.circle"
        case .assigned: return "person.crop.circle.badge.checkmark"
        case .inProgress: return "truck.box"
        case .delivered: return "shippingbox"
        case .completed: return "checkmark.seal"
        case .closed: return "archivebox"
        case .drivers: return "person.2"
        case .overview: return "chart.bar.xaxis"
        case .exceptions: return "exclamationmark.bubble"
        case .cod: return "banknote"
        case .pod: return "checkmark.shield"
        }
    }
}

private struct PendingDriverCommand: Identifiable {
    let id = UUID()
    let action: String
    let driver: PPDeliveryDriverRecord
}

private struct DeliveryDriverChange: Equatable {
    let requestID: String
    let fromUID: String
    let toUID: String
    let state: String
    let revision: Int
}

private extension PPDeliveryRequestRecord {
    func allows(_ action: PPDeliveryAllowedAction) -> Bool {
        allowedActions.contains {
            $0.action == action.action && $0.authority == action.authority &&
                $0.expectedDriverUID == action.expectedDriverUID && $0.expectedRevision == action.expectedRevision &&
                $0.expectedState == action.expectedState
        }
    }
}

/// Canonical fulfillment child and parent identity for the payment-to-delivery handoff.
struct AdminDeliveryOrderFocus: Identifiable, Equatable {
    let requestID: String
    let orderID: String
    var id: String { requestID }
}

@MainActor
private final class DeliveryCommandCenterViewModel: ObservableObject {
    @Published private(set) var snapshot: PPDeliveryCommandCenterSnapshot?
    @Published private(set) var dossier: PPDeliveryDossierSnapshot?
    @Published private(set) var companyMembers: [PPDeliveryCompanyMemberRecord] = []
    @Published private(set) var isLoading = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var isLoadingDossier = false
    @Published private(set) var isLoadingMembers = false
    @Published private(set) var isExecuting = false
    @Published private(set) var incident: DeliveryIncident?
    @Published private(set) var dossierIncident: DeliveryIncident?
    @Published private(set) var commandIncident: DeliveryIncident?
    @Published private(set) var memberIncident: DeliveryIncident?
    @Published private(set) var memberErrorKey: String?
    @Published private(set) var memberConfirmationKey: String?
    @Published var searchText = ""
    @Published var selectedTab: DeliveryAdminTab = .newRequests
    @Published var selectedRequestID: String?
    private var dossierLoadGeneration = UUID()
    private var orderFocus: AdminDeliveryOrderFocus?
    private var lastDriverChange: (change: DeliveryDriverChange, commandID: String)?

    var canExecuteDossierCommands: Bool {
        dossier?.record.requestID == selectedRequestID && dossier != nil &&
            !isExecuting && !isLoadingDossier && dossierIncident == nil && commandIncident == nil
    }

    var records: [PPDeliveryRequestRecord] { snapshot?.records ?? [] }
    var drivers: [PPDeliveryDriverRecord] { snapshot?.drivers ?? [] }
    var exceptions: [PPDeliveryExceptionRecord] { snapshot?.exceptions ?? [] }
    var officialCompanyID: String { deliveryDictionary(snapshot?.carrier)["id"] as? String ?? "" }
    var members: [PPDeliveryCompanyMemberRecord] { companyMembers }
    var driverMembers: [PPDeliveryCompanyMemberRecord] {
        companyMembers.filter { $0.role.lowercased() == "driver" }
    }
    var canManageDrivers: Bool {
        snapshot?.permissionSource == "legacy_official_delivery_bridge" ||
            snapshot?.permissions.contains("delivery.driver.manage") == true
    }

    func member(for driverUID: String) -> PPDeliveryCompanyMemberRecord? {
        companyMembers.first { $0.uid == driverUID }
    }

    func prepareDriverManagementAction() {
        memberIncident = nil
        memberErrorKey = nil
        commandIncident = nil
    }

    var filteredRecords: [PPDeliveryRequestRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return records }
        return records.filter {
            $0.orderNumber.lowercased().contains(query) ||
            $0.orderID.lowercased().contains(query) ||
            $0.requestID.lowercased().contains(query) ||
            $0.customerName.lowercased().contains(query) ||
            $0.assignedDriverName.lowercased().contains(query)
        }
    }

    func records(for tab: DeliveryAdminTab, matchingSearch: Bool = true) -> [PPDeliveryRequestRecord] {
        let queryIsEmpty = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let source = !matchingSearch || queryIsEmpty ? records : filteredRecords
        return source.filter { record in
            let status = record.status.lowercased()
            switch tab {
            case .newRequests: return status == "offered" || status == "pending"
            case .accepted: return status == "accepted_by_company" || status == "accepted"
            case .assigned: return status == "assigned_to_driver" || status == "assigned"
            case .inProgress: return status == "picked_up" || status == "in_transit"
            case .delivered: return status == "delivered"
            case .completed: return status == "completed"
            case .closed: return ["cancelled", "rejected", "failed", "expired", "returned"].contains(status)
            default: return true
            }
        }
    }

    var availableTabs: [DeliveryAdminTab] {
        let deliveryTabs: [DeliveryAdminTab] = [.newRequests, .accepted, .assigned, .inProgress, .delivered, .completed, .closed]
        guard let snapshot else { return deliveryTabs }
        let permissions = Set(snapshot.permissions)
        let legacy = snapshot.permissionSource == "legacy_official_delivery_bridge"
        var result = deliveryTabs
        if legacy || permissions.contains("delivery.driver.view") || permissions.contains("delivery.driver.manage_acceptance") { result.append(.drivers) }
        result.append(.overview)
        result.append(.exceptions)
        if legacy || permissions.contains("delivery.cod.view") { result.append(.cod) }
        if legacy || permissions.contains("delivery.pod.review") { result.append(.pod) }
        return result
    }

    var projectionCounts: [String: Any] {
        let projection = deliveryDictionary(snapshot?.projection)
        return deliveryDictionary(projection["counts"])
    }

    var projectionDriverCounts: [String: Any] {
        let projection = deliveryDictionary(snapshot?.projection)
        return deliveryDictionary(projection["drivers"])
    }

    var availabilityFunnel: [String: Any] {
        let projection = deliveryDictionary(snapshot?.projection)
        return deliveryDictionary(projection["eligibilityFunnel"])
    }

    func count(_ key: String) -> Int { deliveryInteger(projectionCounts, key) }
    func driverCount(_ key: String) -> Int { deliveryInteger(projectionDriverCounts, key) }

    func refresh() async {
        await withCheckedContinuation { continuation in
            load(refresh: true) { continuation.resume() }
        }
    }

    func load(refresh: Bool = false, completion: (@MainActor @Sendable () -> Void)? = nil) {
        guard !isLoading && !isRefreshing else {
            completion?()
            return
        }
        if snapshot == nil { isLoading = true } else { isRefreshing = true }
        incident = nil
        // The Admin service intentionally omits companyId. Infra resolves that
        // request to the canonical or protected legacy Pure Pets official fleet;
        // this screen must never become a mutable third-party carrier selector.
        PPDeliveryService.shared().fetchCommandCenter { [weak self] snapshot, error in
            Task { @MainActor in
                defer { completion?() }
                guard let self else { return }
                self.isLoading = false
                self.isRefreshing = false
                if let error {
                    self.incident = DeliveryIncident.classify(error as NSError)
                    if self.incident?.domainCode == "DELIVERY_PERMISSION_DENIED" {
                        self.snapshot = nil
                        self.companyMembers = []
                        self.dossier = nil
                        self.selectedRequestID = nil
                        self.dossierIncident = nil
                        self.commandIncident = nil
                        self.closeDossier()
                    }
                    return
                }
                guard let snapshot else {
                    let error = NSError(domain: PPDeliveryServiceErrorDomain, code: 1)
                    self.incident = DeliveryIncident.classify(error)
                    return
                }
                self.snapshot = snapshot
                if !self.availableTabs.contains(self.selectedTab) { self.selectedTab = .overview }
                if self.availableTabs.contains(.drivers) {
                    self.loadMembers(companyID: deliveryDictionary(snapshot.carrier)["id"] as? String ?? "")
                } else {
                    self.companyMembers = []
                }
            }
        }
    }

    func loadMembers(companyID: String? = nil) {
        let resolvedCompanyID = (companyID ?? officialCompanyID)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedCompanyID.isEmpty, !isLoadingMembers else { return }
        isLoadingMembers = true
        memberIncident = nil
        memberErrorKey = nil
        PPDeliveryService.shared().fetchCompanyMembers(companyID: resolvedCompanyID) { [weak self] members, error in
            Task { @MainActor in
                guard let self else { return }
                self.isLoadingMembers = false
                guard self.snapshot != nil, self.officialCompanyID == resolvedCompanyID else { return }
                if let error {
                    self.memberIncident = DeliveryIncident.classify(error as NSError)
                    return
                }
                self.companyMembers = members ?? []
            }
        }
    }

    // Idempotency is tied to the reviewed intent and membership revision.
    private var acceptanceCommandIDs: [String: String] = [:]

    func setDriverSelfAcceptance(_ allowed: Bool, driverUID: String) {
        guard let member = member(for: driverUID), member.canManageSelfAcceptance,
              !officialCompanyID.isEmpty, !isExecuting else { return }
        let companyID = officialCompanyID
        let key = "\(companyID)/\(driverUID)/\(member.revision)/\(allowed)"
        let commandID = acceptanceCommandIDs[key] ?? UUID().uuidString
        acceptanceCommandIDs[key] = commandID
        isExecuting = true
        memberIncident = nil
        memberErrorKey = nil
        memberConfirmationKey = nil
        PPDeliveryService.shared().setDriverSelfAcceptance(allowed, driverUID: driverUID,
            companyID: companyID, expectedRevision: member.revision, commandID: commandID) { [weak self] confirmed, error in
            // Cross the queue boundary with value types; UIKit projection
            // objects remain owned by the main-actor view model.
            let confirmedUID = confirmed?.uid ?? ""
            let confirmedAllowed = confirmed?.canSelfAcceptOrders ?? false
            let confirmedCanManage = confirmed?.canManageSelfAcceptance ?? false
            let confirmedRevision = confirmed?.revision ?? 0
            Task { @MainActor in
                guard let self else { return }
                self.isExecuting = false
                guard self.officialCompanyID == companyID else { return }
                if let error {
                    self.recordMemberMutationError(error as NSError)
                    self.loadMembers()
                    return
                }
                guard confirmedUID == driverUID else { return }
                if let index = self.companyMembers.firstIndex(where: { $0.uid == driverUID }) {
                    let current = self.companyMembers[index]
                    current.canSelfAcceptOrders = confirmedAllowed
                    current.canManageSelfAcceptance = confirmedCanManage
                    current.revision = confirmedRevision
                    self.companyMembers[index] = current
                }
                self.acceptanceCommandIDs.removeValue(forKey: key)
                self.memberConfirmationKey = "Delivery_Driver_Acceptance_Saved"
                self.load(refresh: true)
            }
        }
    }

    func inviteDriver(identifier: String, completion: @escaping @Sendable (Bool) -> Void) {
        let safeIdentifier = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !safeIdentifier.isEmpty, !officialCompanyID.isEmpty, canManageDrivers, !isExecuting else {
            completion(false)
            return
        }
        isExecuting = true
        memberIncident = nil
        memberErrorKey = nil
        memberConfirmationKey = nil
        PPDeliveryService.shared().inviteDriver(identifier: safeIdentifier,
                                                companyID: officialCompanyID) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                self.isExecuting = false
                if let error {
                    self.recordMemberMutationError(error as NSError)
                    completion(false)
                    return
                }
                self.memberConfirmationKey = "Delivery_Driver_Invite_Success"
                self.loadMembers()
                self.load(refresh: true)
                completion(true)
            }
        }
    }

    func disableDriver(_ driverUID: String, completion: @escaping @Sendable (Bool) -> Void) {
        guard !driverUID.isEmpty, !officialCompanyID.isEmpty, canManageDrivers, !isExecuting else {
            completion(false)
            return
        }
        isExecuting = true
        memberIncident = nil
        memberErrorKey = nil
        memberConfirmationKey = nil
        PPDeliveryService.shared().disableDriver(driverUID: driverUID,
                                                 companyID: officialCompanyID) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                self.isExecuting = false
                if let error {
                    self.recordMemberMutationError(error as NSError)
                    completion(false)
                    return
                }
                self.memberConfirmationKey = "Delivery_Driver_Disable_Success"
                self.loadMembers()
                self.load(refresh: true)
                completion(true)
            }
        }
    }

    private func recordMemberMutationError(_ error: NSError) {
        // A failed precondition is not necessarily a changed membership.
        // Preserve the server's specific account/grant rejection before the
        // generic Firebase-code and permission fallbacks.
        switch PPDeliveryService.domainCode(for: error) {
        case "DELIVERY_DRIVER_TARGET_ACCOUNT_INACTIVE":
            memberErrorKey = "Delivery_Driver_Error_Account_Inactive"
            return
        case "DELIVERY_DRIVER_TARGET_REGISTRATION_REQUIRED":
            memberErrorKey = "Delivery_Driver_Error_Registration_Required"
            return
        case "DELIVERY_WORKFORCE_GRANT_REQUIRED":
            memberErrorKey = "Delivery_Driver_Error_Workforce_Grant"
            return
        case "DELIVERY_DRIVER_PROVISIONING_AUTHORITY_REQUIRED":
            memberErrorKey = "Delivery_Driver_Error_Provisioning_Authority"
            return
        default:
            break
        }
        if PPDeliveryService.isPermissionError(error) {
            memberIncident = DeliveryIncident.classify(error)
            return
        }
        switch error.code {
        case 3:
            memberErrorKey = "Delivery_Driver_Error_Invalid_Identifier"
        case 5:
            memberErrorKey = "Delivery_Driver_Error_User_Not_Found"
        case 6:
            memberErrorKey = "Delivery_Driver_Error_Already_Member"
        case 9:
            memberErrorKey = "Delivery_Driver_Error_Precondition"
        case 10:
            memberErrorKey = "Delivery_Driver_Error_Conflict"
        default:
            memberErrorKey = "Delivery_Driver_Error_Service"
        }
    }

    func openFocusedOrder(_ focus: AdminDeliveryOrderFocus) {
        guard !focus.requestID.isEmpty, !focus.orderID.isEmpty else { return }
        orderFocus = focus
        searchText = focus.requestID
        selectedRequestID = focus.requestID
        dossier = nil
        dossierIncident = nil
        commandIncident = nil
        loadDossier(requestID: focus.requestID)
    }

    func openDossier(_ record: PPDeliveryRequestRecord) {
        orderFocus = nil
        selectedRequestID = record.requestID
        dossier = nil
        dossierIncident = nil
        commandIncident = nil
        loadDossier(requestID: record.requestID)
    }

    func closeDossier() {
        orderFocus = nil
        dossierLoadGeneration = UUID()
        isLoadingDossier = false
        selectedRequestID = nil
        dossier = nil
        dossierIncident = nil
        commandIncident = nil
    }

    func loadDossier(requestID: String? = nil, preservingCommandIncident: Bool = false) {
        guard let requestID = requestID ?? selectedRequestID, !requestID.isEmpty else { return }
        let generation = UUID()
        dossierLoadGeneration = generation
        isLoadingDossier = true
        dossierIncident = nil
        PPDeliveryService.shared().fetchDossier(requestID: requestID) { [weak self] dossier, error in
            Task { @MainActor in
                guard let self, self.selectedRequestID == requestID,
                      self.dossierLoadGeneration == generation else { return }
                self.isLoadingDossier = false
                if let error {
                    self.dossierIncident = DeliveryIncident.classify(error as NSError)
                    return
                }
                guard let dossier, dossier.record.requestID == requestID else {
                    self.dossierIncident = DeliveryIncident.classify(NSError(domain: PPDeliveryServiceErrorDomain, code: 1))
                    return
                }
                if let focus = self.orderFocus {
                    // Never display a different delivery job even if an ID collides.
                    guard dossier.record.authority == "FULFILLMENT_V1",
                          dossier.record.orderID == focus.orderID else {
                        self.dossier = nil
                        self.dossierIncident = DeliveryIncident.classify(
                            NSError(domain: PPDeliveryServiceErrorDomain, code: 1)
                        )
                        return
                    }
                    let status = dossier.record.status.lowercased()
                    switch status {
                    case "pending", "offered": self.selectedTab = .newRequests
                    case "accepted_by_company", "accepted": self.selectedTab = .accepted
                    case "assigned_to_driver", "assigned": self.selectedTab = .assigned
                    case "picked_up", "in_transit": self.selectedTab = .inProgress
                    case "delivered": self.selectedTab = .delivered
                    case "completed": self.selectedTab = .completed
                    case "cancelled", "rejected", "failed", "expired": self.selectedTab = .closed
                    default: break
                    }
                }
                self.dossier = dossier
                if !preservingCommandIncident { self.commandIncident = nil }
            }
        }
    }

    func execute(_ action: PPDeliveryAllowedAction,
                 driverUID: String? = nil,
                 handoverConfirmed: Bool = false,
                 reason: String? = nil,
                 expectedRequestID: String? = nil) {
        guard let requestID = selectedRequestID, let dossier, canExecuteDossierCommands,
              expectedRequestID == nil || expectedRequestID == requestID,
              dossier.record.allows(action) else { return }

        var commandID = "admin-ios-\(action.action.lowercased())-\(UUID().uuidString)"
        if action.action == "REASSIGN", action.authority == "FULFILLMENT_V1" {
            guard let driverUID, !driverUID.isEmpty, driverUID != action.expectedDriverUID,
                  dossier.record.assignedDriverUID == action.expectedDriverUID,
                  dossier.drivers.contains(where: { $0.uid == driverUID && $0.eligible }) else { return }
            let change = DeliveryDriverChange(requestID: requestID, fromUID: action.expectedDriverUID,
                                              toUID: driverUID, state: action.expectedState, revision: action.expectedRevision)
            if let lastDriverChange, lastDriverChange.change == change {
                commandID = lastDriverChange.commandID
            } else {
                lastDriverChange = (change, commandID)
            }
        }
        let cleanedReason = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        isExecuting = true
        commandIncident = nil
        PPDeliveryService.shared().execute(action: action,
                                           requestID: requestID,
                                           commandID: commandID,
                                           driverUID: driverUID,
                                           handoverConfirmed: handoverConfirmed,
                                           reason: (cleanedReason?.isEmpty == false) ? cleanedReason : nil) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                self.isExecuting = false
                guard self.selectedRequestID == requestID else {
                    self.load(refresh: true)
                    return
                }
                if let error {
                    let classified = DeliveryIncident.classify(error as NSError)
                    self.commandIncident = classified
                    if ["DELIVERY_STATE_CONFLICT", "DELIVERY_DRIVER_NOT_ELIGIBLE", "DELIVERY_PERMISSION_DENIED"]
                        .contains(classified.domainCode) {
                        self.loadDossier(requestID: requestID, preservingCommandIncident: true)
                        self.load(refresh: true)
                    }
                    return
                }
                self.lastDriverChange = nil
                self.loadDossier(requestID: requestID)
                self.load(refresh: true)
            }
        }
    }

    func executeDriver(_ pending: PendingDriverCommand, completion: (@Sendable (Bool) -> Void)? = nil) {
        guard !isExecuting else { return }
        isExecuting = true
        commandIncident = nil
        let commandID = "admin-ios-driver-\(pending.action.lowercased())-\(UUID().uuidString)"
        let latestDriver = self.drivers.first(where: { $0.uid == pending.driver.uid })
        let currentMember = self.member(for: pending.driver.uid)
        let expectedRevision = max(pending.driver.revision, max(latestDriver?.revision ?? 0, currentMember?.revision ?? 0))
        PPDeliveryService.shared().executeDriver(action: pending.action,
                                                 driverUID: pending.driver.uid,
                                                 expectedRevision: expectedRevision,
                                                 commandID: commandID) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                self.isExecuting = false
                if let error {
                    self.commandIncident = DeliveryIncident.classify(error as NSError)
                    self.load(refresh: true)
                    completion?(false)
                    return
                }
                self.memberConfirmationKey = "Delivery_Driver_Command_Success"
                self.load(refresh: true)
                completion?(true)
            }
        }
    }
}

struct AdminDeliveryListView: View {
    let initialOrderFocus: AdminDeliveryOrderFocus?
    @State private var didOpenInitialOrder = false
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var viewModel = DeliveryCommandCenterViewModel()
    @State private var selectedDriver: PPDeliveryDriverRecord?
    @State private var presentsInviteDriver = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @FocusState private var searchFocused: Bool

    init(initialOrderFocus: AdminDeliveryOrderFocus? = nil, onDismiss: (() -> Void)? = nil) {
        self.initialOrderFocus = initialOrderFocus
        self.onDismiss = onDismiss
    }

    var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                workspace
            }
            if viewModel.isExecuting {
                AdminLoadingOverlay(message: deliveryText("Delivery_Command_Applying"))
                    .background(Color.black.opacity(0.08))
                    .accessibilityAddTraits(.isModal)
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: Language.currentLanguageCode()))
        .multilineTextAlignment(.leading)
        .onAppear {
            viewModel.load()
            if !didOpenInitialOrder, let initialOrderFocus {
                didOpenInitialOrder = true
                viewModel.openFocusedOrder(initialOrderFocus)
            }
        }
        .onChange(of: viewModel.incident?.domainCode) { _, code in
            if code == "DELIVERY_PERMISSION_DENIED" {
                selectedDriver = nil
                presentsInviteDriver = false
            }
        }
        .sheet(isPresented: Binding(
            get: { viewModel.selectedRequestID != nil },
            set: { if !$0 { viewModel.closeDossier() } }
        )) {
            DeliveryDossierSheet(viewModel: viewModel)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .sheet(isPresented: Binding(
            get: { selectedDriver != nil },
            set: { if !$0 { selectedDriver = nil } }
        )) {
            if let driver = selectedDriver {
                DeliveryDriverDetailSheet(viewModel: viewModel,
                                          driver: driver,
                                          onDismiss: { selectedDriver = nil })
                    .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            }
        }
        .sheet(isPresented: $presentsInviteDriver) {
            DeliveryDriverInviteSheet(viewModel: viewModel,
                                      onDismiss: { presentsInviteDriver = false })
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
    }

    // MARK: - Delivery workspace

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            AdminSquircleBackButton(action: close)
            Text(deliveryText("DeliveryCompany_NavTitle"))
                .font(AdminType.headline)
                .foregroundStyle(AdminSurface.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Button { viewModel.load(refresh: true) } label: {
                ZStack {
                    if viewModel.isLoading || viewModel.isRefreshing {
                        ProgressView().tint(AdminSurface.primary)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
                .foregroundStyle(AdminSurface.primaryText)
                .frame(width: 44, height: 44)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(DeliveryCompanyCardButtonStyle())
            .disabled(viewModel.isLoading || viewModel.isRefreshing)
            .accessibilityLabel(deliveryText("CommandCenter_Refresh"))
            .accessibilityValue(viewModel.isLoading || viewModel.isRefreshing ? deliveryText("Delivery_Loading_Operations") : "")
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, 8)
        .background(AdminSurface.background)
    }

    private var fleetHeader: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "truck.box.fill")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(AdminSurface.primary)
                    .frame(width: 48, height: 48)
                    .background(AdminSurface.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(deliveryText("DeliveryCompany_Official_Name"))
                        .font(AdminType.title2)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(deliveryText("DeliveryWorkspace_FleetCaption"))
                        .font(AdminType.subheadline)
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            adaptiveRow(spacing: 12) {
                if viewModel.availableTabs.contains(.drivers) {
                    Button { selectTab(.drivers) } label: {
                        Label(deliveryText("DeliveryCompany_Tab_Members"), systemImage: "person.2.fill")
                            .font(AdminType.subheadlineBold)
                            .foregroundStyle(AdminSurface.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .background(AdminSurface.surface, in: Capsule())
                            .overlay(Capsule().strokeBorder(AdminSurface.hairline, lineWidth: 0.5))
                    }
                    .buttonStyle(DeliveryCompanyCardButtonStyle())
                    .accessibilityHint(deliveryText("DeliveryCompany_Dashboard_MembersShortcutSubtitle"))
                }
                if !utilityTabs.isEmpty {
                    Menu {
                        ForEach(utilityTabs) { tab in
                            Button { selectTab(tab) } label: {
                                Label(deliveryText(tab.titleKey), systemImage: tab.symbol)
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "slider.horizontal.3")
                            Text(deliveryText("DeliveryWorkspace_Tools"))
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                        }
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityHint(deliveryText("DeliveryWorkspace_ToolsHint"))
                }
            }
            if let snapshot = viewModel.snapshot {
                Label(freshnessLabel(snapshot), systemImage: viewModel.incident == nil ? "clock" : "exclamationmark.arrow.triangle.2.circlepath")
                    .font(AdminType.caption1)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                if snapshot.permissionSource == "legacy_official_delivery_bridge" {
                    Label(deliveryText("Delivery_Legacy_Permission_Warning"), systemImage: "exclamationmark.shield")
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var utilityTabs: [DeliveryAdminTab] {
        viewModel.availableTabs.filter { !$0.isDeliveryFilter }
    }

    private func selectTab(_ tab: DeliveryAdminTab) {
        searchFocused = false
        viewModel.selectedTab = tab
    }

    private func freshnessLabel(_ snapshot: PPDeliveryCommandCenterSnapshot) -> String {
        if viewModel.isRefreshing { return deliveryText("DeliveryWorkspace_Refreshing") }
        if viewModel.incident != nil { return deliveryText("DeliveryWorkspace_PreviousData") }
        let generatedAt = deliveryDictionary(snapshot.projection)["generatedAt"]
        guard deliveryDate(generatedAt) != nil else { return deliveryText("DeliveryWorkspace_UnknownFreshness") }
        return deliveryFormat("DeliveryWorkspace_Updated", deliveryDateText(generatedAt))
    }

    private func adaptiveRow<Content: View>(spacing: CGFloat, @ViewBuilder content: @escaping () -> Content) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(alignment: .center, spacing: spacing))
        return layout { content() }
    }

    private var queueHeading: some View {
        adaptiveRow(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(deliveryText(viewModel.selectedTab.isDeliveryFilter ? "DeliveryWorkspace_Queue" : "DeliveryWorkspace_Tools"))
                    .font(AdminType.captionBold)
                    .foregroundStyle(AdminSurface.secondaryText)
                Text(deliveryText(viewModel.selectedTab.titleKey))
                    .font(AdminType.title)
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if viewModel.snapshot != nil && viewModel.selectedTab.isDeliveryFilter {
                Text(deliveryNumber(viewModel.records(for: viewModel.selectedTab).count))
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(AdminSurface.primary)
                    .fixedSize()
                    .accessibilityLabel(deliveryFormat("DeliveryWorkspace_ResultCount", deliveryNumber(viewModel.records(for: viewModel.selectedTab).count)))
            }
        }
        .padding(.top, 8)
        .id("delivery-queue")
    }

    private var tabRail: some View {
        ScrollViewReader { rail in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(viewModel.availableTabs.filter(\.isDeliveryFilter)) { tab in
                        let selected = viewModel.selectedTab == tab
                        Button { selectTab(tab) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    Text(deliveryText(tab.titleKey))
                                        .font(AdminType.subheadlineBold)
                                    if viewModel.snapshot != nil {
                                        Text(deliveryNumber(viewModel.records(for: tab, matchingSearch: false).count))
                                            .font(.system(.caption, design: .rounded, weight: .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(selected ? AdminSurface.primary : AdminSurface.secondaryText)
                                    }
                                }
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.top, 8)
                                Capsule()
                                    .fill(selected ? AdminSurface.primary : .clear)
                                    .frame(height: 3)
                            }
                            .foregroundStyle(selected ? AdminSurface.primaryText : AdminSurface.secondaryText)
                            .frame(minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(tab.id)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityLabel(deliveryText(tab.titleKey))
                        .accessibilityValue(viewModel.snapshot == nil ? "" : deliveryFormat("DeliveryWorkspace_LoadedCount", deliveryNumber(viewModel.records(for: tab, matchingSearch: false).count)))
                    }
                }
            }
            .onChange(of: viewModel.selectedTab) { _, tab in
                guard tab.isDeliveryFilter else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    rail.scrollTo(tab.id, anchor: .center)
                }
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(AdminSurface.hairline).frame(height: 0.5) }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(AdminSurface.secondaryText)
                .accessibilityHidden(true)
            TextField(deliveryText("DeliveryWorkspace_Search"), text: $viewModel.searchText)
                .font(AdminType.body)
                .foregroundStyle(AdminSurface.primaryText)
                .multilineTextAlignment(.leading)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
                .onSubmit { searchFocused = false }
                .accessibilityLabel(deliveryText("Delivery_Search"))
                .frame(minHeight: 48)
            if !viewModel.searchText.isEmpty {
                Button { viewModel.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AdminSurface.secondaryText)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(deliveryText("DeliveryWorkspace_ClearSearch"))
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, viewModel.searchText.isEmpty ? 16 : 4)
        .padding(.vertical, 2)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(searchFocused ? AdminSurface.primary : AdminSurface.hairline, lineWidth: searchFocused ? 1.5 : 0.5))
        .tint(AdminSurface.primary)
    }

    private var workspace: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    fleetHeader
                    if viewModel.snapshot != nil {
                        if let incident = viewModel.incident {
                            DeliveryIncidentPanel(incident: incident, retry: { viewModel.load(refresh: true) })
                        }
                        if let incident = viewModel.commandIncident, viewModel.selectedRequestID == nil {
                            DeliveryIncidentPanel(incident: incident, retry: nil)
                        }
                        queueHeading
                        tabRail
                        if viewModel.selectedTab.isDeliveryFilter {
                            searchField
                        }
                    }
                    content
                }
                .padding(.horizontal, AdminSpacing.screenMargin)
                .padding(.top, 16)
                .padding(.bottom, 32)
                .frame(maxWidth: 960)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await viewModel.refresh() }
            .onChange(of: viewModel.selectedTab) { _, _ in
                // Keep the selected queue and its first request together.
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    scroll.scrollTo("delivery-queue", anchor: .top)
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.isLoading && viewModel.snapshot == nil {
            AdminLoadingOverlay(message: deliveryText("Delivery_Loading_Operations"))
                .frame(maxWidth: .infinity, minHeight: 240)
        } else if let incident = viewModel.incident, viewModel.snapshot == nil {
            DeliveryIncidentPanel(incident: incident, retry: { viewModel.load() })
        } else if viewModel.snapshot != nil {
            switch viewModel.selectedTab {
            case .newRequests, .accepted, .assigned, .inProgress, .delivered, .completed, .closed:
                deliveryList(viewModel.records(for: viewModel.selectedTab), emptyKey: "DeliveryCompany_Empty_Title")
            case .overview: overview
            case .drivers: drivers
            case .exceptions: exceptions
            case .cod: codQueue
            case .pod: podQueue
            }
        }
    }

    private var overview: some View {
        VStack(spacing: 16) {
            primaryDecision
            metrics
            availability
            fleetHealth
            if !viewModel.exceptions.isEmpty { exceptionList(Array(viewModel.exceptions.prefix(5))) }
            deliveryList(Array(viewModel.records.prefix(8)), emptyKey: "Delivery_Empty")
        }
    }

    private var primaryDecision: some View {
        let critical = viewModel.exceptions.first { $0.severity == "CRITICAL" || $0.severity == "HIGH" }
        return AdminCard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: critical == nil ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(critical == nil ? .green : .orange)
                    .frame(width: 40, height: 40)
                    .background((critical == nil ? Color.green : Color.orange).opacity(0.10), in: Circle())
                VStack(alignment: .leading, spacing: 5) {
                    Text(deliveryText(critical == nil ? "Delivery_Primary_Ready" : "Delivery_Primary_Attention"))
                        .font(AdminType.headline)
                        .foregroundColor(AdminSurface.primaryText)
                    Text(critical.map { deliveryEnumText($0.reasonCode) } ?? deliveryText("Delivery_Primary_No_Blocker"))
                        .font(AdminType.subheadline)
                        .foregroundColor(AdminSurface.secondaryText)
                }
                Spacer()
                if let critical {
                    AdminStatusBadge(text: deliveryEnumText(critical.severity), status: critical.severity == "CRITICAL" ? .error : .warning)
                }
            }
            .padding(16)
            .accessibilityElement(children: .combine)
        }
    }

    private var metrics: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
            metric(viewModel.count("unassigned"), "Delivery_Metric_Unassigned", "tray.full", .orange)
            metric(viewModel.count("assignmentBlocked"), "Delivery_Metric_Assignment_Blocked", "person.crop.circle.badge.exclamationmark", .red)
            metric(viewModel.count("active"), "Delivery_Metric_Active", "truck.box", .blue)
            metric(viewModel.count("inTransit"), "Delivery_Metric_In_Transit", "location", AdminSurface.primary)
            metric(viewModel.count("codAttention"), "Delivery_Metric_COD_Attention", "banknote", .orange)
            metric(viewModel.count("podAttention"), "Delivery_Metric_POD_Attention", "signature", .purple)
        }
    }

    private func metric(_ value: Int, _ titleKey: String, _ symbol: String, _ color: Color) -> some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: symbol).foregroundColor(color)
                    Spacer()
                    Text("\(value)")
                        .font(.system(size: 25, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(AdminSurface.primaryText)
                }
                Text(deliveryText(titleKey))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.secondaryText)
            }
            .padding(14)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var availability: some View {
        let funnel = viewModel.availabilityFunnel
        let rows = funnel["rows"] as? [[String: Any]] ?? []
        let reasons = deliveryDictionary(funnel["reasons"])
        AdminCard {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader("Delivery_Driver_Availability", symbol: "person.2.badge.gearshape")
                if rows.isEmpty {
                    Text(deliveryText("Delivery_Driver_Evidence_Empty"))
                        .font(AdminType.subheadline)
                        .foregroundColor(AdminSurface.secondaryText)
                } else {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack {
                            Text(deliveryFunnelLabel(row["key"] as? String ?? ""))
                                .font(AdminType.subheadline)
                                .foregroundColor(AdminSurface.secondaryText)
                            Spacer()
                            Text("\(deliveryInteger(row, "count"))")
                                .font(AdminType.headline)
                                .monospacedDigit()
                                .foregroundColor(AdminSurface.primaryText)
                        }
                    }
                }
                if !reasons.isEmpty {
                    Divider()
                    Text(deliveryText("Delivery_Why_Unavailable"))
                        .font(AdminType.captionBold)
                        .foregroundColor(AdminSurface.primaryText)
                    ForEach(reasons.keys.sorted(), id: \.self) { reason in
                        HStack {
                            Text(deliveryEnumText(reason)).font(AdminType.caption1)
                            Spacer()
                            Text("\((reasons[reason] as? NSNumber)?.intValue ?? 0)").monospacedDigit()
                        }
                        .foregroundColor(AdminSurface.secondaryText)
                    }
                }
            }
            .padding(16)
        }
    }

    private var fleetHealth: some View {
        let capabilities = deliveryDictionary(viewModel.snapshot?.capabilities)
        return AdminCard {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader("Delivery_Fleet_Health", symbol: "gauge.with.dots.needle.50percent")
                HStack(spacing: 14) {
                    fleetMetric(viewModel.driverCount("online"), "Delivery_Driver_Online")
                    fleetMetric(viewModel.driverCount("available"), "Delivery_Driver_Available")
                    fleetMetric(viewModel.driverCount("busy"), "Delivery_Driver_Busy")
                    fleetMetric(viewModel.driverCount("unavailable"), "Delivery_Driver_Unavailable")
                }
                Divider()
                Label(
                    deliveryText(viewModel.snapshot?.fleet.configurationState == "CONFIGURED"
                                 ? "Delivery_Fleet_Entities_Available"
                                 : "Delivery_Fleet_Entities_Not_Configured"),
                    systemImage: "truck.box"
                )
                .font(AdminType.caption1)
                .foregroundColor(AdminSurface.secondaryText)
                Label(
                    deliveryText((capabilities["map"] as? String) == "NOT_CONFIGURED"
                                 ? "Delivery_Map_Not_Configured"
                                 : "Delivery_Map_Provider_Not_Configured"),
                    systemImage: "map"
                )
                .font(AdminType.caption1)
                .foregroundColor(AdminSurface.secondaryText)
            }
            .padding(16)
        }
    }

    private func fleetMetric(_ value: Int, _ key: String) -> some View {
        VStack(spacing: 4) {
            Text("\(value)").font(AdminType.headline).monospacedDigit().foregroundColor(AdminSurface.primaryText)
            Text(deliveryText(key)).font(AdminType.caption1).foregroundColor(AdminSurface.secondaryText).lineLimit(2)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var drivers: some View {
        VStack(spacing: 14) {
            driverManagementHero
            if let confirmationKey = viewModel.memberConfirmationKey {
                Label(deliveryText(confirmationKey), systemImage: "checkmark.circle.fill")
                    .font(AdminType.calloutBold)
                    .foregroundColor(.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityElement(children: .combine)
            }
            if let incident = viewModel.memberIncident {
                DeliveryIncidentPanel(incident: incident, retry: { viewModel.loadMembers() })
            }
            if let errorKey = viewModel.memberErrorKey {
                Label(deliveryText(errorKey), systemImage: "exclamationmark.triangle.fill")
                    .font(AdminType.calloutBold)
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityElement(children: .combine)
            }
            if viewModel.isLoadingMembers && viewModel.companyMembers.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().tint(AdminSurface.primary)
                    Text(deliveryText("Delivery_Driver_Loading_Members"))
                        .font(AdminType.callout)
                        .foregroundColor(AdminSurface.secondaryText)
                }
                .frame(maxWidth: .infinity, minHeight: 88)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            if viewModel.drivers.isEmpty {
                AdminEmptyStateView(symbol: "person.2.slash",
                                    title: deliveryText("Delivery_Drivers_Empty"),
                                    subtitle: deliveryText("Delivery_Driver_Evidence_Empty"))
                    .frame(minHeight: 300)
            } else {
                ForEach(viewModel.drivers, id: \.uid) { driver in
                    driverCard(driver)
                }
            }
        }
    }

    private var driverManagementHero: some View {
        let activeCount = viewModel.drivers.filter { $0.accountStatus.uppercased() == "ACTIVE" }.count
        let availableCount = viewModel.drivers.filter {
            driverCanReceiveOffers($0, member: viewModel.member(for: $0.uid))
        }.count
        return AdminCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "person.3.sequence.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(AdminSurface.primary)
                        .frame(width: 48, height: 48)
                        .background(AdminSurface.primary.opacity(0.11), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(deliveryText("Delivery_Driver_Management_Title"))
                            .font(AdminType.title2)
                            .foregroundColor(AdminSurface.primaryText)
                            .accessibilityAddTraits(.isHeader)
                        Text(deliveryText("Delivery_Driver_Management_Subtitle"))
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    Spacer(minLength: 8)
                    if viewModel.canManageDrivers {
                        Button {
                            viewModel.prepareDriverManagementAction()
                            presentsInviteDriver = true
                        } label: {
                            Label(deliveryText("Delivery_Driver_Invite"), systemImage: "person.badge.plus")
                                .font(AdminType.captionBold)
                                .padding(.horizontal, 13)
                                .frame(minHeight: 44)
                                .foregroundColor(.white)
                                .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(deliveryText("Delivery_Driver_Invite_Hint"))
                    }
                }
                HStack(spacing: 10) {
                    driverSummaryMetric("\(viewModel.drivers.count)", "Delivery_Driver_Total")
                    driverSummaryMetric("\(activeCount)", "Delivery_Driver_Active")
                    driverSummaryMetric("\(availableCount)", "Delivery_Driver_Available")
                }
            }
            .padding(18)
        }
    }

    private func driverSummaryMetric(_ value: String, _ titleKey: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(AdminType.headline)
                .monospacedDigit()
                .foregroundColor(AdminSurface.primaryText)
            Text(deliveryText(titleKey))
                .font(AdminType.caption2)
                .foregroundColor(AdminSurface.secondaryText)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .padding(.horizontal, 12)
        .background(AdminSurface.background.opacity(0.82), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func driverCard(_ driver: PPDeliveryDriverRecord) -> some View {
        let member = viewModel.member(for: driver.uid)
        let available = driverCanReceiveOffers(driver, member: member)
        let availabilityColor: Color = available ? .green : .orange
        return Button {
            viewModel.prepareDriverManagementAction()
            selectedDriver = driver
        } label: {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(AdminSurface.surface)
                    .overlay {
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .stroke(AdminSurface.hairline.opacity(0.42), lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.07), radius: 20, y: 10)

                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        driverAvatar(member, name: driver.displayName)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(driver.displayName)
                            .font(AdminType.title3)
                            .foregroundColor(AdminSurface.primaryText)
                        Text(driver.phone.isEmpty
                             ? driver.uid
                             : deliveryFormat("DeliveryCompany_Members_Phone_Format", driver.phone))
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 8)
                    Text(available
                         ? deliveryText("DeliveryCompany_Members_Available")
                         : deliveryText("DeliveryCompany_Members_Unavailable"))
                        .font(AdminType.caption2Bold)
                        .foregroundColor(availabilityColor)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 23)
                        .background(availabilityColor.opacity(0.10), in: Capsule())
                    }

                    HStack(spacing: 8) {
                        memberPill(deliveryEnumText(driver.shiftStatus), symbol: "clock")
                        memberPill(deliveryEnumText(driver.workState), symbol: "steeringwheel")
                        memberPill(deliveryFormat("DeliveryCompany_Members_ActiveCount_Format", driver.activeDeliveryCount),
                                   symbol: "shippingbox.fill")
                    }

                    if !available {
                        Label(driverBlockerText(driver, member: member), systemImage: "info.circle")
                            .font(AdminType.caption1)
                            .foregroundColor(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 8) {
                        Label(deliveryText("Delivery_Driver_Open_Profile"), systemImage: "person.text.rectangle")
                            .font(AdminType.captionBold)
                            .foregroundColor(AdminSurface.primary)
                        Spacer()
                        Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(AdminSurface.secondaryText)
                            .accessibilityHidden(true)
                    }
                }
                .padding(18)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(deliveryText("Delivery_Driver_Open_Profile_Hint"))
    }

    @ViewBuilder
    private func driverAvatar(_ member: PPDeliveryCompanyMemberRecord?, name: String) -> some View {
        if let rawURL = member?.photoURL,
           let url = URL(string: rawURL),
           !rawURL.isEmpty {
            AdminRemoteImage(
                url: url,
                contentMode: .fill,
                targetSize: CGSize(width: 48, height: 48),
                loading: { PPPeekabooAvatar(name: name) }
            ) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(AdminSurface.primary)
                    .background(AdminSurface.primary.opacity(0.10))
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
            .accessibilityHidden(true)
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 24, weight: .semibold))
                .foregroundColor(AdminSurface.primary)
                .frame(width: 48, height: 48)
                .background(AdminSurface.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 19, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    private func memberPill(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(AdminType.caption2)
            .foregroundColor(AdminSurface.secondaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.76)
            .padding(.horizontal, 9)
            .frame(minHeight: 30)
            .background(AdminSurface.background.opacity(0.78), in: Capsule())
            .frame(maxWidth: .infinity)
    }

    private func driverFact(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(deliveryText(key)).font(AdminType.caption1).foregroundColor(AdminSurface.secondaryText)
            Text(value).font(AdminType.captionBold).foregroundColor(AdminSurface.primaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var exceptions: some View {
        exceptionList(viewModel.exceptions)
    }

    private var codQueue: some View {
        let records = viewModel.records.filter {
            !["", "NOT_APPLICABLE", "RECONCILED"].contains($0.codStatus.uppercased())
        }
        return deliveryList(records, emptyKey: "Delivery_COD_Empty")
    }

    private var podQueue: some View {
        let records = viewModel.records.filter {
            ["delivered", "completed"].contains($0.status.lowercased()) && $0.podStatus.uppercased() != "COMPLETE"
        }
        return deliveryList(records, emptyKey: "Delivery_POD_Empty")
    }

    @ViewBuilder
    private func deliveryList(_ records: [PPDeliveryRequestRecord], emptyKey: String) -> some View {
        let isSearching = viewModel.selectedTab.isDeliveryFilter && !viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if records.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: isSearching ? "magnifyingglass" : "tray")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(AdminSurface.primary)
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
                Text(deliveryText(isSearching ? "DeliveryWorkspace_NoMatches" : emptyKey))
                    .font(AdminType.title2)
                    .foregroundStyle(AdminSurface.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text(deliveryText(isSearching ? "DeliveryWorkspace_NoMatchesDetail"
                                  : (emptyKey == "DeliveryCompany_Empty_Title" ? "DeliveryCompany_Empty_Subtitle" : "Delivery_Empty_Detail")))
                    .font(AdminType.body)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if isSearching {
                    Button(deliveryText("DeliveryWorkspace_ClearSearch")) { viewModel.searchText = "" }
                        .font(AdminType.headline)
                        .foregroundStyle(AdminSurface.primary)
                        .frame(minHeight: 44)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: 220, alignment: .leading)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if viewModel.selectedTab.isDeliveryFilter {
                    Text(deliveryText("DeliveryWorkspace_LoadedScope"))
                        .font(AdminType.caption1)
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize || horizontalSizeClass != .regular
                          ? [GridItem(.flexible())]
                          : [GridItem(.adaptive(minimum: 340), spacing: 16, alignment: .top)], spacing: 16) {
                    ForEach(records, id: \.requestID) { record in
                        deliveryCard(record)
                    }
                }
            }
        }
    }

    private func deliveryCard(_ record: PPDeliveryRequestRecord) -> some View {
        Button { viewModel.openDossier(record) } label: {
            DeliveryDispatchCard(record: record)
        }
        .buttonStyle(DeliveryCompanyCardButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(deliveryText("Delivery_Open_Dossier_Hint"))
    }

    @ViewBuilder
    private func exceptionList(_ exceptions: [PPDeliveryExceptionRecord]) -> some View {
        if exceptions.isEmpty {
            AdminEmptyStateView(symbol: "checkmark.shield",
                                title: deliveryText("Delivery_Exceptions_Empty"),
                                subtitle: deliveryText("Delivery_Exceptions_Empty_Detail"))
                .frame(minHeight: 280)
        } else {
            LazyVStack(spacing: 10) {
                ForEach(exceptions, id: \.exceptionID) { exception in
                    AdminCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(deliveryEnumText(exception.type)).font(AdminType.headline).foregroundColor(AdminSurface.primaryText)
                                Spacer()
                                AdminStatusBadge(text: deliveryEnumText(exception.severity),
                                                 status: exception.severity == "CRITICAL" ? .error : .warning)
                            }
                            Text(deliveryEnumText(exception.reasonCode))
                                .font(AdminType.subheadline)
                                .foregroundColor(AdminSurface.secondaryText)
                            Text(exception.deliveryJobID)
                                .font(AdminType.caption1)
                                .foregroundColor(AdminSurface.secondaryText)
                                .textSelection(.enabled)
                        }
                        .padding(15)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func sectionHeader(_ key: String, symbol: String) -> some View {
        Label(deliveryText(key), systemImage: symbol)
            .font(AdminType.headline)
            .foregroundColor(AdminSurface.primaryText)
            .accessibilityAddTraits(.isHeader)
    }

    private func close() {
        if let onDismiss { onDismiss() } else { dismiss() }
    }
}

/// A delivery request is a route with an owner, rather than a stack of metrics.
/// This view only displays the service projection; the dossier owns every action.
private struct DeliveryDispatchCard: View {
    let record: PPDeliveryRequestRecord
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var statusColor: Color { deliveryStatusColor(record.status) }
    private var rowLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            rowLayout {
                VStack(alignment: .leading, spacing: 5) {
                    Text(deliveryText("DeliveryWorkspace_OrderReference"))
                        .font(AdminType.caption1)
                        .foregroundStyle(AdminSurface.secondaryText)
                    Text(deliveryReference(record))
                        .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(deliveryFormat("DeliveryCompany_Order_Format", deliveryReference(record)))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: 6, height: 6).accessibilityHidden(true)
                    Text(deliveryStatusText(record.status))
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(statusColor.opacity(0.09), in: Capsule())
            }
            route
            Rectangle().fill(AdminSurface.hairline).frame(height: 0.5).accessibilityHidden(true)
            rowLayout {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "person.crop.circle")
                        .font(.system(.title3, weight: .regular))
                        .foregroundStyle(AdminSurface.secondaryText)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(deliveryText("DeliveryWorkspace_Driver"))
                            .font(AdminType.caption1)
                            .foregroundStyle(AdminSurface.secondaryText)
                        Text(driverName)
                            .font(AdminType.subheadlineBold)
                            .foregroundStyle(AdminSurface.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(deliveryText("DeliveryWorkspace_Fee"))
                        .font(AdminType.caption1)
                        .foregroundStyle(AdminSurface.secondaryText)
                    Text(record.deliveryFee == nil
                         ? deliveryText("DeliveryWorkspace_Unspecified")
                         : "\u{2068}\(deliveryCurrencyText(record.deliveryFee, currency: deliveryCurrencyCode(for: record)))\u{2069}")
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                timing
                HStack(spacing: 8) {
                    Text(deliveryText("DeliveryWorkspace_ViewRequest"))
                        .font(AdminType.subheadlineBold)
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.forward")
                        .font(.system(size: 14, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(AdminSurface.primary)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.75), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.025), radius: 12, y: 5)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var driverName: String {
        if !record.assignedDriverName.isEmpty { return record.assignedDriverName }
        return deliveryText(record.assignedDriverUID.isEmpty ? "DeliveryCompany_Unassigned" : "DeliveryWorkspace_AssignedDriver")
    }

    private var route: some View {
        VStack(alignment: .leading, spacing: 0) {
            routeStop(title: "DeliveryCompany_Pickup", address: record.pickupAddress, destination: false)
            routeStop(title: "DeliveryCompany_Dropoff", address: record.dropoffAddress, destination: true)
        }
    }

    private func routeStop(title: String, address: Any?, destination: Bool) -> some View {
        let addressText = deliveryAddressText(address)
        let missing = addressText == deliveryText("Delivery_Not_Available")
        return HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 4) {
                Image(systemName: destination ? "mappin.circle.fill" : "circle.inset.filled")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(destination ? AdminSurface.primary : AdminSurface.secondaryText)
                    .frame(width: 20, height: 20)
                if !destination {
                    Rectangle().fill(AdminSurface.hairline).frame(width: 1)
                }
            }
            .padding(.top, 2)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(deliveryText(title))
                    .font(AdminType.caption1)
                    .foregroundStyle(AdminSurface.secondaryText)
                Text(missing ? deliveryText("DeliveryWorkspace_AddressMissing") : addressText)
                    .font(missing ? AdminType.subheadline : AdminType.bodyBold)
                    .foregroundStyle(missing ? AdminSurface.secondaryText : AdminSurface.primaryText)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, destination ? 0 : 16)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var timing: some View {
        VStack(alignment: .leading, spacing: 3) {
            if record.createdAt != nil {
                Text(deliveryFormat("DeliveryWorkspace_Created", deliveryDateText(record.createdAt)))
            }
            if record.updatedAt != nil {
                Text(deliveryFormat("DeliveryWorkspace_Updated", deliveryDateText(record.updatedAt)))
            }
            if record.createdAt == nil && record.updatedAt == nil {
                Text(deliveryText("DeliveryWorkspace_TimingMissing"))
            }
        }
        .font(AdminType.caption1)
        .foregroundStyle(AdminSurface.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct DeliveryIncidentPanel: View {
    let incident: DeliveryIncident
    let retry: (() -> Void)?

    var body: some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 12) {
                Label(deliveryText(incident.stateKey), systemImage: "exclamationmark.triangle.fill")
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.crimson)
                    .accessibilityAddTraits(.isHeader)
                incidentRow("Delivery_Error_Label_State", incident.stateKey)
                incidentRow("Delivery_Error_Label_Cause", incident.causeKey)
                incidentRow("Delivery_Error_Label_Impact", incident.impactKey)
                incidentRow("Delivery_Error_Label_Recovery", incident.recoveryKey)
                Text(incident.domainCode)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(AdminSurface.secondaryText)
                    .textSelection(.enabled)
                if let retry {
                    Button(deliveryText("Retry"), action: retry)
                        .buttonStyle(.borderedProminent)
                        .tint(AdminSurface.primary)
                }
            }
            .padding(16)
        }
    }

    private func incidentRow(_ labelKey: String, _ valueKey: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(deliveryText(labelKey)).font(AdminType.captionBold).foregroundColor(AdminSurface.secondaryText)
            Text(deliveryText(valueKey)).font(AdminType.subheadline).foregroundColor(AdminSurface.primaryText)
        }
    }
}

private struct PendingDeliveryCommand: Identifiable {
    let id = UUID()
    let action: PPDeliveryAllowedAction
    let driverUID: String?
    let handoverConfirmed: Bool
    let reason: String?
}

private struct PendingDeliveryAssignment: Identifiable {
    let id = UUID()
    let requestID: String
    let currentDriverName: String
    let action: PPDeliveryAllowedAction
}

private enum DeliveryDossierPage: String, CaseIterable, Identifiable {
    case route, commands, record
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .route: return "Delivery_Dossier_Tab_Route"
        case .commands: return "Delivery_Dossier_Tab_Commands"
        case .record: return "Delivery_Dossier_Tab_Record"
        }
    }
    var symbol: String {
        switch self {
        case .route: return "map"
        case .commands: return "bolt.circle"
        case .record: return "doc.text.magnifyingglass"
        }
    }
}

private enum DeliveryRouteStopFocus: String, CaseIterable, Identifiable {
    case pickup, dropoff
    var id: String { rawValue }
    var titleKey: String {
        self == .pickup ? "DeliveryCompany_Pickup" : "DeliveryCompany_Dropoff"
    }
}

private enum DeliveryDetailSection: Hashable {
    case collection, proof, activity, progress, references, manifest
}

private struct DeliveryDetailEvent: Identifiable {
    let id: String
    let data: [String: Any]
}

private struct DeliveryDossierMapRepresentable: UIViewRepresentable {
    let pickupCoord: CLLocationCoordinate2D?
    let dropoffCoord: CLLocationCoordinate2D?
    let pickupTitle: String
    let dropoffTitle: String
    let focusedStop: DeliveryRouteStopFocus

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(frame: .zero)
        map.showsCompass = true
        map.showsScale = true
        map.pointOfInterestFilter = .excludingAll
        return map
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        mapView.removeAnnotations(mapView.annotations)
        var annotations: [MKPointAnnotation] = []
        if let pickupCoord {
            let pin = MKPointAnnotation()
            pin.coordinate = pickupCoord
            pin.title = pickupTitle
            annotations.append(pin)
        }
        if let dropoffCoord {
            let pin = MKPointAnnotation()
            pin.coordinate = dropoffCoord
            pin.title = dropoffTitle
            annotations.append(pin)
        }
        mapView.addAnnotations(annotations)
        let target = focusedStop == .pickup ? (pickupCoord ?? dropoffCoord) : (dropoffCoord ?? pickupCoord)
        if let p = pickupCoord, let d = dropoffCoord {
            let minLat = min(p.latitude, d.latitude)
            let maxLat = max(p.latitude, d.latitude)
            let minLng = min(p.longitude, d.longitude)
            let maxLng = max(p.longitude, d.longitude)
            let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2.0, longitude: (minLng + maxLng) / 2.0)
            let span = MKCoordinateSpan(latitudeDelta: max(0.02, (maxLat - minLat) * 1.55),
                                        longitudeDelta: max(0.02, (maxLng - minLng) * 1.55))
            mapView.setRegion(MKCoordinateRegion(center: center, span: span), animated: false)
        } else if let target {
            let region = MKCoordinateRegion(center: target,
                                            span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015))
            mapView.setRegion(region, animated: false)
        }
    }
}

private struct DeliveryDossierMapPreviewSheet: View {
    let record: PPDeliveryRequestRecord
    @State var focusedStop: DeliveryRouteStopFocus
    @Environment(\.dismiss) private var dismiss
    @State private var copiedCoords = false

    private var pickupCoord: CLLocationCoordinate2D? { deliveryAddressCoordinate(record.pickupAddress) }
    private var dropoffCoord: CLLocationCoordinate2D? { deliveryAddressCoordinate(record.dropoffAddress) }
    private var activeCoord: CLLocationCoordinate2D? {
        focusedStop == .pickup ? pickupCoord : dropoffCoord
    }
    private var activeAddress: String {
        deliveryAddressText(focusedStop == .pickup ? record.pickupAddress : record.dropoffAddress)
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Picker("", selection: $focusedStop) {
                    Text(deliveryText("DeliveryCompany_Pickup")).tag(DeliveryRouteStopFocus.pickup)
                    Text(deliveryText("DeliveryCompany_Dropoff")).tag(DeliveryRouteStopFocus.dropoff)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                DeliveryDossierMapRepresentable(
                    pickupCoord: pickupCoord,
                    dropoffCoord: dropoffCoord,
                    pickupTitle: deliveryAddressTitle(record.pickupAddress) ?? deliveryText("DeliveryCompany_Pickup"),
                    dropoffTitle: deliveryAddressTitle(record.dropoffAddress) ?? deliveryText("DeliveryCompany_Dropoff"),
                    focusedStop: focusedStop
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(alignment: .leading, spacing: 10) {
                    Text(activeAddress)
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let coord = activeCoord {
                        let coordText = String(format: "%.6f, %.6f", coord.latitude, coord.longitude)
                        HStack(spacing: 10) {
                            Text("\u{2066}\(coordText)\u{2069}")
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(AdminSurface.secondaryText)
                            Spacer()
                            Button {
                                UIPasteboard.general.string = coordText
                                copiedCoords = true
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedCoords = false }
                            } label: {
                                Label(deliveryText(copiedCoords ? "Delivery_Dossier_CoordsCopied" : "Delivery_Dossier_CopyCoords"),
                                      systemImage: copiedCoords ? "checkmark.circle.fill" : "doc.on.doc")
                                    .font(AdminType.captionBold)
                                    .foregroundStyle(copiedCoords ? AdminSurface.emerald : AdminSurface.primary)
                            }
                            .frame(minHeight: 44)
                        }
                        Button {
                            let mapItem = MKMapItem(placemark: MKPlacemark(coordinate: coord))
                            mapItem.name = focusedStop == .pickup
                                ? (deliveryAddressTitle(record.pickupAddress) ?? deliveryText("DeliveryCompany_Pickup"))
                                : (deliveryAddressTitle(record.dropoffAddress) ?? deliveryText("DeliveryCompany_Dropoff"))
                            mapItem.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
                        } label: {
                            Label(deliveryText("Delivery_Dossier_OpenMaps"), systemImage: "map.fill")
                                .font(AdminType.subheadlineBold)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    } else {
                        Text(deliveryText("Delivery_Dossier_NoCoords"))
                            .font(AdminType.footnote)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                }
                .padding(16)
                .background(AdminSurface.surface)
            }
            .background(AdminSurface.background.ignoresSafeArea())
            .navigationTitle(deliveryText("Delivery_Dossier_MapPreview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(deliveryText("Close")) { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: Language.currentLanguageCode()))
    }
}

@MainActor
private struct DeliveryDossierSheet: View {
    @ObservedObject var viewModel: DeliveryCommandCenterViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedPage: DeliveryDossierPage = .route
    @State private var focusedStop: DeliveryRouteStopFocus = .pickup
    @State private var pendingAssignment: PendingDeliveryAssignment?
    @State private var handoverConfirmed = false
    @State private var operatorReason = ""
    @State private var copiedReference = false
    @State private var copiedStopCoords = false
    @State private var showMapPreview = false
    @State private var expandedSections: Set<DeliveryDetailSection> = [.collection, .proof, .activity]

    var body: some View {
        VStack(spacing: 0) {
            sheetHeader
            if viewModel.isLoadingDossier && viewModel.dossier != nil {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(AdminSurface.primary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let incident = viewModel.commandIncident {
                        DeliveryIncidentPanel(incident: incident, retry: {
                            viewModel.loadDossier()
                        })
                        .disabled(viewModel.isLoadingDossier || viewModel.isExecuting)
                    }
                    if usesInlineFooter && viewModel.isExecuting { actionFooter }
                    if viewModel.isLoadingDossier && viewModel.dossier == nil {
                        AdminLoadingOverlay(message: deliveryText("Delivery_Loading_Dossier"))
                            .frame(maxWidth: .infinity, minHeight: 280)
                    } else if let incident = viewModel.dossierIncident {
                        DeliveryIncidentPanel(incident: incident, retry: {
                            viewModel.loadDossier()
                        })
                    } else if let dossier = viewModel.dossier {
                        dossierContent(dossier)
                    } else {
                        DeliveryIncidentPanel(
                            incident: DeliveryIncident.classify(NSError(domain: PPDeliveryServiceErrorDomain, code: 1)),
                            retry: { viewModel.loadDossier() }
                        )
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 28)
                .frame(maxWidth: 780)
                .frame(maxWidth: .infinity)
            }
        }
        .background(AdminSurface.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !usesInlineFooter { actionFooter }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: Language.currentLanguageCode()))
        .multilineTextAlignment(.leading)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .interactiveDismissDisabled(viewModel.isExecuting)
        .accessibilityAction(.escape) { close() }
        .onChange(of: viewModel.dossier?.record.revision) { _, _ in
            handoverConfirmed = false
            operatorReason = ""
        }
        .onChange(of: viewModel.dossier.map { ObjectIdentifier($0) }) { _, _ in
            guard let pending = pendingAssignment else { return }
            let record = viewModel.dossier?.record
            if record?.requestID != pending.requestID || record?.allows(pending.action) != true {
                pendingAssignment = nil
            }
        }
        .onChange(of: viewModel.dossierIncident?.id) { _, issue in
            if issue != nil { pendingAssignment = nil }
        }
        .sheet(isPresented: $showMapPreview) {
            if let record = viewModel.dossier?.record {
                DeliveryDossierMapPreviewSheet(record: record, focusedStop: focusedStop)
            }
        }
        .sheet(item: $pendingAssignment) { pending in
            DeliveryDriverPickerSheet(
                action: pending.action,
                currentDriverName: pending.currentDriverName,
                drivers: (viewModel.dossier?.drivers ?? []).filter {
                    $0.uid != viewModel.dossier?.record.assignedDriverUID &&
                        (pending.action.action != "REASSIGN" || $0.eligible)
                },
                isExecuting: !viewModel.canExecuteDossierCommands,
                refresh: { viewModel.loadDossier() }
            ) { driver in
                pendingAssignment = nil
                viewModel.execute(pending.action, driverUID: driver.uid, expectedRequestID: pending.requestID)
            }
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
    }

    // MARK: - Sheet ownership and next action

    private var usesInlineFooter: Bool {
        dynamicTypeSize.isAccessibilitySize || verticalSizeClass == .compact
    }

    private var canReviewDeliveryDrivers: Bool {
        viewModel.availableTabs.contains(.drivers)
    }

    private var deliveryAcceptanceAction: PPDeliveryAllowedAction? {
        viewModel.dossier?.record.allowedActions.first { $0.action == "ACCEPT_AND_ASSIGN" }
    }

    private var replacementAction: PPDeliveryAllowedAction? {
        viewModel.dossier?.record.allowedActions.first { $0.action == "REASSIGN" && $0.authority == "FULFILLMENT_V1" }
    }

    private var actionableCompanyCommands: [PPDeliveryAllowedAction] {
        guard let record = viewModel.dossier?.record, record.authority != "FULFILLMENT_V1" else { return [] }
        let evidenceNames: Set<String> = ["DELIVER", "FINALIZE_POD"]
        return record.allowedActions.filter { !evidenceNames.contains($0.action) }
    }

    private func openDriverPicker(_ action: PPDeliveryAllowedAction) {
        guard viewModel.canExecuteDossierCommands, let record = viewModel.dossier?.record else { return }
        pendingAssignment = PendingDeliveryAssignment(requestID: record.requestID,
                                                      currentDriverName: driverName(record), action: action)
    }

    private func openDriverDirectory() {
        guard canReviewDeliveryDrivers, !viewModel.isExecuting else { return }
        viewModel.selectedTab = .drivers
        close()
    }

    private var needsDeliveryAcceptance: Bool {
        guard let record = viewModel.dossier?.record else { return false }
        return record.authority == "FULFILLMENT_V1" && ["offered", "pending"].contains(record.status.lowercased())
    }

    private func hasPrimaryFooterCTA(_ record: PPDeliveryRequestRecord) -> Bool {
        if record.authority == "FULFILLMENT_V1" {
            return replacementAction != nil || (needsDeliveryAcceptance && deliveryAcceptanceAction != nil)
        }
        return !actionableCompanyCommands.isEmpty && selectedPage != .commands
    }

    private var deliveryFooterTitle: String {
        if replacementAction != nil { return deliveryText("DeliveryDetail_ChangeDriver") }
        if needsDeliveryAcceptance { return deliveryText("DeliveryDetail_AcceptDelivery") }
        return deliveryText("Delivery_Dossier_OpenCommands")
    }

    private var footerSymbol: String {
        if replacementAction != nil { return "arrow.triangle.2.circlepath" }
        if needsDeliveryAcceptance { return "checkmark.circle" }
        return "bolt.circle.fill"
    }

    private var footerHint: String {
        if replacementAction != nil { return deliveryText("DeliveryDetail_ChangeDriverHint") }
        if needsDeliveryAcceptance { return deliveryText("DeliveryDetail_AcceptHint") }
        return deliveryText("DeliveryDetail_ActionNotice")
    }

    private func continueDelivery() {
        guard viewModel.canExecuteDossierCommands else { return }
        if let action = replacementAction {
            openDriverPicker(action)
        } else if needsDeliveryAcceptance, let action = deliveryAcceptanceAction {
            openDriverPicker(action)
        } else if !actionableCompanyCommands.isEmpty {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                selectedPage = .commands
            }
        }
    }

    // MARK: - Pinned Mission Header (Android Pro DeliveryDossierWorkspace Parity)

    private var sheetHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(deliveryText("DeliveryCompany_Detail_NavTitle"))
                        .font(AdminType.headline)
                        .foregroundStyle(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let record = viewModel.dossier?.record {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(deliveryStatusColor(record.status))
                                .frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                            Text(deliveryStatusText(record.status))
                                .font(AdminType.captionBold)
                                .foregroundStyle(deliveryStatusColor(record.status))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button { viewModel.loadDossier() } label: {
                    ZStack {
                        if viewModel.isLoadingDossier {
                            ProgressView().tint(AdminSurface.primary)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 16, weight: .semibold))
                        }
                    }
                    .foregroundStyle(AdminSurface.secondaryText)
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.surface, in: Circle())
                }
                .buttonStyle(DeliveryCompanyCardButtonStyle())
                .disabled(viewModel.isLoadingDossier || viewModel.isExecuting)
                .accessibilityLabel(deliveryText("CommandCenter_Refresh"))

                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(AdminSurface.primaryText)
                        .frame(width: 44, height: 44)
                        .background(AdminSurface.surface, in: Circle())
                }
                .buttonStyle(DeliveryCompanyCardButtonStyle())
                .disabled(viewModel.isExecuting)
                .accessibilityLabel(deliveryText("Close"))
            }

            // One-tap Copy Reference Pill (matches Android Pro DeliveryDossierWorkspace)
            if let record = viewModel.dossier?.record {
                let reference = deliveryReference(record)
                Button {
                    UIPasteboard.general.string = reference
                    copiedReference = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedReference = false }
                } label: {
                    HStack(spacing: 10) {
                        Text("\u{2066}\(reference)\u{2069}")
                            .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                            .foregroundStyle(AdminSurface.primaryText)
                            .lineLimit(1)
                        Spacer()
                        Label(
                            deliveryText(copiedReference ? "Delivery_Dossier_CopiedRef" : "Delivery_Dossier_CopyRef"),
                            systemImage: copiedReference ? "checkmark.circle.fill" : "doc.on.doc"
                        )
                        .font(AdminType.captionBold)
                        .foregroundStyle(copiedReference ? AdminSurface.emerald : AdminSurface.primary)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(AdminSurface.hairline.opacity(0.65), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(AdminSurface.background)
        .overlay(alignment: .bottom) { Rectangle().fill(AdminSurface.hairline.opacity(0.6)).frame(height: 0.5) }
    }

    @ViewBuilder
    private var actionFooter: some View {
        if viewModel.isExecuting {
            HStack(spacing: 12) {
                ProgressView().tint(AdminSurface.primary)
                Text(deliveryText("Delivery_Command_Applying"))
                    .font(AdminType.bodyBold)
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(AdminSurface.surface)
            .accessibilityElement(children: .combine)
        } else if let record = viewModel.dossier?.record,
                  viewModel.dossierIncident == nil,
                  hasPrimaryFooterCTA(record) {
            VStack(alignment: .leading, spacing: 10) {
                Button(action: continueDelivery) {
                    HStack(spacing: 12) {
                        Image(systemName: footerSymbol)
                            .font(.system(.body, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(deliveryFooterTitle)
                            .font(AdminType.headline)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.forward")
                            .font(.system(.body, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .frame(minHeight: 52)
                    .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(DeliveryCompanyCardButtonStyle())
                .disabled(!viewModel.canExecuteDossierCommands)
                .opacity(viewModel.canExecuteDossierCommands ? 1 : 0.55)
                .accessibilityHint(footerHint)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
            .background(AdminSurface.surface)
            .overlay(alignment: .top) { Rectangle().fill(AdminSurface.hairline).frame(height: 0.5) }
        }
    }

    private func close() {
        guard !viewModel.isExecuting else { return }
        viewModel.closeDossier()
        dismiss()
    }

    private func presentCommandAlert(for pending: PendingDeliveryCommand) {
        let action = pending.action.action
        let title = deliveryCommandConfirmationTitle(action)
        let message = deliveryCommandConfirmationMessage(action)
        let destructive = ["REJECT", "CANCEL", "FAIL"].contains(action)
        let iconName = destructive ? "exclamationmark.triangle.fill" : "questionmark.circle.fill"
        let icon = UIImage(systemName: iconName)

        PPAlertHelper.showConfirmation(
            in: nil,
            title: title,
            subtitle: message,
            confirmButton: deliveryText("Confirm"),
            cancelButton: deliveryText("Cancel"),
            icon: icon,
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                viewModel.execute(pending.action,
                                  driverUID: pending.driverUID,
                                  handoverConfirmed: pending.handoverConfirmed,
                                  reason: pending.reason)
            },
            cancelBlock: nil
        )
    }

    // MARK: - Unified Mission Hero & 3-Tab Segmented Workspace

    private func dossierContent(_ dossier: PPDeliveryDossierSnapshot) -> some View {
        let record = dossier.record
        return VStack(alignment: .leading, spacing: 18) {
            unifiedMissionHero(dossier)
            if usesInlineFooter && !viewModel.isExecuting && hasPrimaryFooterCTA(record) {
                actionFooter
            }
            dossierTabBar(record)
            switch selectedPage {
            case .route:
                routeTabContent(dossier)
            case .commands:
                commandsTabContent(dossier)
            case .record:
                recordTabContent(dossier)
            }
        }
    }

    private func resolvedCarrierName(_ dossier: PPDeliveryDossierSnapshot) -> String {
        if !dossier.record.carrierName.isEmpty { return dossier.record.carrierName }
        let carrierDict = deliveryDictionary(dossier.carrier)
        if let name = (carrierDict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return deliveryText("DeliveryCompany_Official_Name")
    }

    private func deliveryPhaseIndex(_ status: String) -> Int {
        switch status.lowercased() {
        case "pending", "offered", "accepted_by_company", "accepted", "assigned_to_driver", "assigned":
            return 0
        case "picked_up", "in_transit":
            return 1
        case "delivered":
            return 2
        case "completed":
            return 3
        default:
            return -1
        }
    }

    private func unifiedMissionHero(_ dossier: PPDeliveryDossierSnapshot) -> some View {
        let record = dossier.record
        let phaseIndex = deliveryPhaseIndex(record.status)
        let cod = deliveryDictionary(record.cod)
        let codCurrency = (cod["currency"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedCodCurrency = codCurrency.isEmpty ? deliveryCurrencyCode(for: record) : codCurrency
        let codExpected = cod["expectedAmount"] as? NSNumber
        let codStatusUpper = record.codStatus.uppercased()
        let codSettled = ["RECONCILED", "SETTLED", "COLLECTED"].contains(codStatusUpper)
        let codRequired = (codExpected?.doubleValue ?? 0.0) > 0.0 || codStatusUpper == "PENDING" || codStatusUpper == "EXPECTED"

        return VStack(alignment: .leading, spacing: 16) {
            // Band 1: Carrier + Freshness + Status
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(resolvedCarrierName(dossier))
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(AdminSurface.primary)
                    Text(record.updatedAt == nil
                         ? deliveryText("DeliveryWorkspace_UnknownFreshness")
                         : deliveryFormat("DeliveryWorkspace_Updated", deliveryDateText(record.updatedAt)))
                        .font(AdminType.caption1)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                AdminStatusBadge(
                    text: deliveryStatusText(record.status),
                    status: deliveryStatusBadge(record.status)
                )
            }

            sectionRule

            // Band 2: 4-Phase Delivery Progress Stepper (matches Android Pro DriverHeroProgressBand)
            if phaseIndex >= 0 {
                let steps: [(String, String)] = [
                    ("Delivery_Dossier_Step_Pickup", "shippingbox.fill"),
                    ("Delivery_Dossier_Step_Transit", "truck.box.fill"),
                    ("Delivery_Dossier_Step_Deliver", "checkmark.seal.fill"),
                    ("Delivery_Dossier_Step_Close", "flag.checkered")
                ]
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(deliveryFormat("Delivery_Dossier_StepCounter_Format", min(phaseIndex + 1, 4)))
                            .font(AdminType.captionBold)
                            .foregroundStyle(AdminSurface.primary)
                        Spacer()
                        Text(deliveryStatusText(record.status))
                            .font(AdminType.caption1)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                    let stepLayout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: 6))
                    stepLayout {
                        ForEach(Array(steps.enumerated()), id: \.offset) { idx, step in
                            let completed = idx < phaseIndex || (phaseIndex == 3 && idx == 3)
                            let active = idx == phaseIndex && !completed
                            HStack(spacing: 6) {
                                ZStack {
                                    Circle()
                                        .fill(completed ? AdminSurface.emerald : (active ? AdminSurface.primary : AdminSurface.control))
                                        .frame(width: 24, height: 24)
                                    Image(systemName: completed ? "checkmark" : step.1)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle((completed || active) ? .white : AdminSurface.secondaryText)
                                }
                                Text(deliveryText(step.0))
                                    .font(active ? AdminType.captionBold : AdminType.caption1)
                                    .foregroundStyle((completed || active) ? AdminSurface.primaryText : AdminSurface.secondaryText)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(AdminSurface.crimson)
                    Text(deliveryStatusText(record.status))
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(AdminSurface.crimson)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AdminSurface.crimson.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            sectionRule

            // Band 3: Financial & Cash Collection Strip (matches Android Pro DriverCollectionBand)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: codRequired ? "banknote.fill" : "checkmark.shield.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(codSettled ? AdminSurface.emerald : (codRequired ? AdminSurface.amber : AdminSurface.secondaryText))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(codSettled
                             ? deliveryText("Delivery_Dossier_CashSettled")
                             : (codRequired ? deliveryText("Delivery_Dossier_CashDue") : deliveryText("Delivery_Dossier_NoCashRequired")))
                            .font(AdminType.captionBold)
                            .foregroundStyle(codSettled ? AdminSurface.emerald : (codRequired ? AdminSurface.amber : AdminSurface.secondaryText))
                        if let codExpected, codExpected.doubleValue > 0 {
                            Text(deliveryMoneyText(codExpected, currency: resolvedCodCurrency))
                                .font(AdminType.title3)
                                .foregroundStyle(AdminSurface.primaryText)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(deliveryText("DeliveryWorkspace_Fee"))
                            .font(AdminType.caption1)
                            .foregroundStyle(AdminSurface.secondaryText)
                        Text(record.deliveryFee == nil
                             ? deliveryText("DeliveryWorkspace_Unspecified")
                             : deliveryCurrencyText(record.deliveryFee, currency: deliveryCurrencyCode(for: record)))
                            .font(AdminType.subheadlineBold)
                            .foregroundStyle(AdminSurface.primaryText)
                    }
                }
                if !record.paymentMethod.isEmpty {
                    HStack(spacing: 6) {
                        Text(deliveryText("Delivery_Dossier_PaymentMethod"))
                            .font(AdminType.caption1)
                            .foregroundStyle(AdminSurface.secondaryText)
                        Text("·").foregroundStyle(AdminSurface.secondaryText)
                        Text(deliveryEnumText(record.paymentMethod))
                            .font(AdminType.captionBold)
                            .foregroundStyle(AdminSurface.primaryText)
                    }
                }
            }
            .padding(14)
            .background(
                (codRequired && !codSettled ? AdminSurface.amber.opacity(0.09) : AdminSurface.control.opacity(0.7)),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder(AdminSurface.hairline.opacity(0.7), lineWidth: 0.5))
    }

    private func dossierTabBar(_ record: PPDeliveryRequestRecord) -> some View {
        let commandCount = record.authority == "FULFILLMENT_V1"
            ? record.allowedActions.count
            : actionableCompanyCommands.count
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            ForEach(DeliveryDossierPage.allCases) { page in
                let isSelected = selectedPage == page
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        selectedPage = page
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: page.symbol)
                            .font(.system(size: 13, weight: .semibold))
                        Text(deliveryText(page.titleKey))
                            .font(AdminType.subheadlineBold)
                            .lineLimit(1)
                        if page == .commands && commandCount > 0 {
                            Text("\(commandCount)")
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background((isSelected ? Color.white.opacity(0.24) : AdminSurface.primary.opacity(0.14)),
                                            in: Capsule())
                        }
                    }
                    .foregroundStyle(isSelected ? .white : AdminSurface.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(isSelected ? AdminSurface.primary : AdminSurface.surface,
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isSelected ? Color.clear : AdminSurface.hairline.opacity(0.7), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Tab 1: Route, Itinerary, Map Workbench, Driver & Manifest

    private func routeTabContent(_ dossier: PPDeliveryDossierSnapshot) -> some View {
        let record = dossier.record
        return VStack(alignment: .leading, spacing: 16) {
            routeDocument(dossier)
            routeToolsCard(record)
            if record.manifestAvailable {
                manifestCard(record)
            }
        }
    }

    private func routeDocument(_ dossier: PPDeliveryDossierSnapshot) -> some View {
        let record = dossier.record
        let assignedDriver = dossier.drivers.first { $0.uid == record.assignedDriverUID && !record.assignedDriverUID.isEmpty }
        return VStack(alignment: .leading, spacing: 18) {
            Label(deliveryText("DeliveryDetail_Journey"), systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                .font(AdminType.headline)
                .foregroundStyle(AdminSurface.primaryText)
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 0) {
                routeStop("01", title: "DeliveryCompany_Pickup", address: record.pickupAddress, isDestination: false)
                routeStop("02", title: "DeliveryCompany_Dropoff", address: record.dropoffAddress, isDestination: true)
            }

            sectionRule

            // Assigned Driver & Customer Row (with live telemetry + direct Call Driver)
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 10) {
                    driverSummary(record, driverRecord: assignedDriver)
                    if let phone = assignedDriver?.phone.trimmingCharacters(in: .whitespacesAndNewlines),
                       !phone.isEmpty,
                       let telURL = URL(string: "tel://\(phone.replacingOccurrences(of: " ", with: ""))") {
                        Link(destination: telURL) {
                            Label(deliveryText("Delivery_Dossier_CallDriver"), systemImage: "phone.fill")
                                .font(AdminType.captionBold)
                                .foregroundStyle(AdminSurface.primary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(AdminSurface.primarySoft, in: Capsule())
                        }
                    }
                }
                personSummary("Delivery_Dossier_Customer", value: record.customerName.isEmpty
                              ? deliveryText("DeliveryDetail_CustomerMissing") : record.customerName, symbol: "person")
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(AdminSurface.hairline.opacity(0.7), lineWidth: 0.5))
    }

    private func routeToolsCard(_ record: PPDeliveryRequestRecord) -> some View {
        let activeAddressRaw = focusedStop == .pickup ? record.pickupAddress : record.dropoffAddress
        let activeCoord = deliveryAddressCoordinate(activeAddressRaw)
        let anyCoord = deliveryAddressCoordinate(record.pickupAddress) != nil || deliveryAddressCoordinate(record.dropoffAddress) != nil
        return VStack(alignment: .leading, spacing: 12) {
            Label(deliveryText("Delivery_Dossier_RouteTools_Title"), systemImage: "map.fill")
                .font(AdminType.headline)
                .foregroundStyle(AdminSurface.primaryText)

            Picker("", selection: $focusedStop) {
                Text(deliveryText("DeliveryCompany_Pickup")).tag(DeliveryRouteStopFocus.pickup)
                Text(deliveryText("DeliveryCompany_Dropoff")).tag(DeliveryRouteStopFocus.dropoff)
            }
            .pickerStyle(.segmented)

            if let coord = activeCoord {
                let coordText = String(format: "%.6f, %.6f", coord.latitude, coord.longitude)
                Text("\u{2066}\(coordText)\u{2069}")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(AdminSurface.secondaryText)
            } else {
                Text(deliveryText("Delivery_Dossier_NoCoords"))
                    .font(AdminType.caption1)
                    .foregroundStyle(AdminSurface.secondaryText)
            }

            LazyVGrid(columns: dynamicTypeSize.isAccessibilitySize
                      ? [GridItem(.flexible())]
                      : [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                Button {
                    showMapPreview = true
                } label: {
                    Label(deliveryText("Delivery_Dossier_MapPreview"), systemImage: "map")
                        .font(AdminType.captionBold)
                        .foregroundStyle(anyCoord ? AdminSurface.primary : AdminSurface.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(anyCoord ? AdminSurface.primarySoft : AdminSurface.control,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(!anyCoord)

                Button {
                    guard let coord = activeCoord else { return }
                    let item = MKMapItem(placemark: MKPlacemark(coordinate: coord))
                    item.name = deliveryAddressTitle(activeAddressRaw) ?? deliveryText(focusedStop.titleKey)
                    item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
                } label: {
                    Label(deliveryText("Delivery_Dossier_OpenMaps"), systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(AdminType.captionBold)
                        .foregroundStyle(activeCoord != nil ? .white : AdminSurface.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(activeCoord != nil ? AdminSurface.primary : AdminSurface.control,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(activeCoord == nil)

                Button {
                    guard let coord = activeCoord else { return }
                    UIPasteboard.general.string = String(format: "%.6f, %.6f", coord.latitude, coord.longitude)
                    copiedStopCoords = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { copiedStopCoords = false }
                } label: {
                    Label(deliveryText(copiedStopCoords ? "Delivery_Dossier_CoordsCopied" : "Delivery_Dossier_CopyCoords"),
                          systemImage: copiedStopCoords ? "checkmark.circle.fill" : "location.viewfinder")
                        .font(AdminType.captionBold)
                        .foregroundStyle(copiedStopCoords ? AdminSurface.emerald : (activeCoord != nil ? AdminSurface.primaryText : AdminSurface.secondaryText))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .disabled(activeCoord == nil)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(AdminSurface.hairline.opacity(0.7), lineWidth: 0.5))
    }

    private func manifestCard(_ record: PPDeliveryRequestRecord) -> some View {
        let items = record.manifestItems
        let countSummary = deliveryFormat("Delivery_Dossier_Manifest_Count_Format", record.manifestTotalLineCount)
        return VStack(alignment: .leading, spacing: 0) {
            DisclosureGroup(isExpanded: expansion(for: .manifest)) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(items, id: \.lineID) { item in
                        let itemTitle = Language.isRTL()
                            ? (item.nameAr.isEmpty ? item.nameEn : item.nameAr)
                            : (item.nameEn.isEmpty ? item.nameAr : item.nameEn)
                        HStack(alignment: .top, spacing: 10) {
                            Text("×\(item.quantity)")
                                .font(.system(.caption, design: .monospaced, weight: .bold))
                                .foregroundStyle(AdminSurface.primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(AdminSurface.primarySoft, in: Capsule())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(itemTitle.isEmpty ? item.itemID : itemTitle)
                                    .font(AdminType.subheadlineBold)
                                    .foregroundStyle(AdminSurface.primaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                                if !item.variant.isEmpty {
                                    Text(item.variant)
                                        .font(AdminType.caption1)
                                        .foregroundStyle(AdminSurface.secondaryText)
                                }
                                if !item.options.isEmpty {
                                    let optLine = item.options.compactMap { pair -> String? in
                                        guard let k = pair["name"], let v = pair["value"] else { return nil }
                                        return "\(k): \(v)"
                                    }.joined(separator: " · ")
                                    if !optLine.isEmpty {
                                        Text(optLine)
                                            .font(AdminType.caption1)
                                            .foregroundStyle(AdminSurface.secondaryText)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(10)
                        .background(AdminSurface.control.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if record.manifestTruncated {
                        Text(deliveryFormat("Delivery_Dossier_Manifest_Truncated_Format", items.count, record.manifestTotalLineCount))
                            .font(AdminType.caption1)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                }
                .padding(.top, 12)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "shippingbox.fill")
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(AdminSurface.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(deliveryText("Delivery_Dossier_Manifest_Title"))
                            .font(AdminType.headline)
                            .foregroundStyle(AdminSurface.primaryText)
                        Text(countSummary)
                            .font(AdminType.caption1)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                    Spacer()
                }
                .frame(minHeight: 44)
            }
            .tint(AdminSurface.secondaryText)
        }
        .padding(18)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(AdminSurface.hairline.opacity(0.7), lineWidth: 0.5))
    }

    private func routeStop(_ badge: String, title: String, address: Any?, isDestination: Bool) -> some View {
        let branchTitle = deliveryAddressTitle(address)
        let value = deliveryAddressText(address)
        let bluePlate = deliveryAddressBluePlate(address)
        let missing = value == deliveryText("Delivery_Not_Available")
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 6) {
                Text(badge)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(isDestination ? .white : AdminSurface.primary)
                    .frame(width: 26, height: 26)
                    .background(isDestination ? AdminSurface.primary : AdminSurface.primarySoft, in: Circle())
                if !isDestination {
                    Rectangle().fill(AdminSurface.hairline).frame(width: 1.5)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(deliveryText(title))
                    .font(AdminType.captionBold)
                    .foregroundStyle(AdminSurface.secondaryText)
                if let branchTitle, branchTitle != value {
                    Text(branchTitle)
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(AdminSurface.primaryText)
                }
                Text(missing ? deliveryText("DeliveryWorkspace_AddressMissing") : value)
                    .font(missing ? AdminType.body : AdminType.subheadline)
                    .foregroundStyle(missing ? AdminSurface.secondaryText : AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let bluePlate, !value.contains(bluePlate) {
                    Text(bluePlate)
                        .font(AdminType.caption1)
                        .foregroundStyle(AdminSurface.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, isDestination ? 0 : 20)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func driverSummary(_ record: PPDeliveryRequestRecord, driverRecord: PPDeliveryDriverRecord?) -> some View {
        let subtitle: String? = {
            guard let driverRecord else { return nil }
            let stateText = deliveryEnumText(driverRecord.workState.isEmpty ? driverRecord.presence : driverRecord.workState)
            return deliveryFormat("Delivery_Dossier_DriverLive_Format", stateText, driverRecord.activeDeliveryCount)
        }()
        let summary = VStack(alignment: .leading, spacing: 3) {
            personSummary("DeliveryWorkspace_Driver", value: driverName(record), symbol: "person.crop.circle")
            if let subtitle {
                Text(subtitle)
                    .font(AdminType.caption1)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .padding(.leading, 34)
            }
        }
        if replacementAction != nil && canReviewDeliveryDrivers {
            Button(action: openDriverDirectory) {
                HStack(spacing: 4) {
                    summary
                    Image(systemName: "chevron.forward").font(AdminType.captionBold).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(deliveryText("DeliveryDetail_DriversAction"))
            .accessibilityValue(driverName(record))
            .accessibilityHint(deliveryText("DeliveryDetail_DriversHint"))
        } else {
            summary
        }
    }

    private func driverName(_ record: PPDeliveryRequestRecord) -> String {
        if !record.assignedDriverName.isEmpty { return record.assignedDriverName }
        return deliveryText(record.assignedDriverUID.isEmpty ? "DeliveryCompany_Unassigned" : "DeliveryWorkspace_AssignedDriver")
    }

    private func personSummary(_ key: String, value: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(.body, weight: .medium))
                .foregroundStyle(AdminSurface.secondaryText)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(deliveryText(key)).font(AdminType.caption1).foregroundStyle(AdminSurface.secondaryText)
                Text(value)
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Tab 2: Operator Commands & Prerequisites

    private func commandsTabContent(_ dossier: PPDeliveryDossierSnapshot) -> some View {
        let record = dossier.record
        let eligibleCount = dossier.drivers.filter(\.eligible).count
        let unavailableCount = max(0, dossier.drivers.count - eligibleCount)
        let assignmentNames: Set<String> = ["ACCEPT_AND_ASSIGN", "ASSIGN", "REASSIGN"]
        let reasonRequiredNames: Set<String> = ["REJECT", "CANCEL", "FAIL"]
        let actions: [PPDeliveryAllowedAction] = record.authority == "FULFILLMENT_V1"
            ? record.allowedActions
            : actionableCompanyCommands
        let hasReasonAction = actions.contains { reasonRequiredNames.contains($0.action) }
        let trimmedReason = operatorReason.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 16) {
            if !dossier.drivers.isEmpty && actions.contains(where: { assignmentNames.contains($0.action) }) {
                HStack(spacing: 8) {
                    Image(systemName: "person.2.fill")
                        .foregroundStyle(eligibleCount > 0 ? AdminSurface.emerald : AdminSurface.amber)
                    Text(deliveryFormat("Delivery_Dossier_EligibleFunnel_Format", eligibleCount, unavailableCount))
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.primaryText)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(AdminSurface.hairline.opacity(0.6), lineWidth: 0.5))
            }

            if actions.isEmpty {
                AdminEmptyStateView(
                    symbol: "checkmark.seal",
                    title: deliveryText("Delivery_Dossier_NoCommands_Title"),
                    subtitle: deliveryText("Delivery_Dossier_NoCommands_Subtitle")
                )
            } else {
                if hasReasonAction || actions.contains(where: { $0.action == "RECONCILE_COD" }) {
                    VStack(alignment: .leading, spacing: 12) {
                        if hasReasonAction {
                            Text(deliveryText("Delivery_Dossier_OperatorNote_Title"))
                                .font(AdminType.subheadlineBold)
                                .foregroundStyle(AdminSurface.primaryText)
                            TextField(deliveryText("Delivery_Dossier_OperatorNote_Placeholder"), text: $operatorReason, axis: .vertical)
                                .lineLimit(2...4)
                                .font(AdminType.body)
                                .padding(12)
                                .background(AdminSurface.fieldBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(AdminSurface.hairline.opacity(0.75), lineWidth: 0.75))
                            Text(deliveryText("Delivery_Dossier_OperatorNote_Required"))
                                .font(AdminType.caption1)
                                .foregroundStyle(AdminSurface.secondaryText)
                        }
                        if actions.contains(where: { $0.action == "RECONCILE_COD" }) {
                            Toggle(deliveryText("Delivery_COD_Handover_Confirmed"), isOn: $handoverConfirmed)
                                .font(AdminType.body)
                                .tint(AdminSurface.primary)
                        }
                    }
                    .padding(18)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(AdminSurface.hairline.opacity(0.7), lineWidth: 0.5))
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(deliveryText("DeliveryDetail_NextActions"))
                        .font(AdminType.headline)
                        .foregroundStyle(AdminSurface.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Text(deliveryText("DeliveryDetail_ActionNotice"))
                        .font(AdminType.footnote)
                        .foregroundStyle(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    ForEach(actions, id: \.action) { action in
                        let requiresHandover = action.action == "RECONCILE_COD"
                        let requiresReason = reasonRequiredNames.contains(action.action)
                        let enabled = (!requiresHandover || handoverConfirmed) && (!requiresReason || !trimmedReason.isEmpty)
                        deliveryActionButton(action, enabled: enabled) {
                            if assignmentNames.contains(action.action) {
                                openDriverPicker(action)
                            } else {
                                let pending = PendingDeliveryCommand(
                                    action: action,
                                    driverUID: nil,
                                    handoverConfirmed: requiresHandover ? handoverConfirmed : false,
                                    reason: trimmedReason.isEmpty ? nil : trimmedReason
                                )
                                presentCommandAlert(for: pending)
                            }
                        }
                    }
                }
                .padding(18)
                .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(AdminSurface.hairline.opacity(0.7), lineWidth: 0.5))
                .disabled(viewModel.isExecuting || viewModel.isLoadingDossier || viewModel.dossierIncident != nil)
            }
        }
    }

    // MARK: - Tab 3: Record (COD Vault, POD Audit Trail, Timeline, Technical References)

    private func recordTabContent(_ dossier: PPDeliveryDossierSnapshot) -> some View {
        let record = dossier.record
        return VStack(alignment: .leading, spacing: 14) {
            codSection(record)
            podSection(record)
            eventSection(dossier.events.map { $0 as Any })
            referencesSection(record)
            progressSection(record)
        }
    }

    private var sectionRule: some View {
        Rectangle().fill(AdminSurface.hairline).frame(height: 0.5).accessibilityHidden(true)
    }

    private func adaptiveRow<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return layout { content() }
    }

    private func expansion(for section: DeliveryDetailSection) -> Binding<Bool> {
        Binding(get: { expandedSections.contains(section) }, set: { expanded in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                if expanded { expandedSections.insert(section) }
                else { expandedSections.remove(section) }
            }
        })
    }

    private func detailDisclosure<Content: View>(_ section: DeliveryDetailSection,
                                                 title: String, symbol: String, summary: String,
                                                 @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(spacing: 0) {
            DisclosureGroup(isExpanded: expansion(for: section)) {
                VStack(alignment: .leading, spacing: 8) { content() }
                    .padding(.top, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: symbol)
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(AdminSurface.primary)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(deliveryText(title))
                            .font(AdminType.headline)
                            .foregroundStyle(AdminSurface.primaryText)
                        Text(summary)
                            .font(AdminType.caption1)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .tint(AdminSurface.secondaryText)
        }
        .padding(16)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(AdminSurface.hairline.opacity(0.7), lineWidth: 0.5))
    }

    private func dossierFact(_ labelKey: String, _ rawValue: String, technical: Bool = false) -> some View {
        let value = rawValue.isEmpty ? deliveryText("Delivery_Not_Available") : rawValue
        return adaptiveRow {
            Text(deliveryText(labelKey))
                .font(AdminType.footnote)
                .foregroundStyle(AdminSurface.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(technical ? "\u{2066}\(value)\u{2069}" : value)
                .font(technical ? .system(.footnote, design: .monospaced) : AdminType.subheadlineBold)
                .foregroundStyle(AdminSurface.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func codSection(_ record: PPDeliveryRequestRecord) -> some View {
        let cod = deliveryDictionary(record.cod)
        let rawCurrency = (cod["currency"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let currency = rawCurrency.isEmpty ? deliveryCurrencyCode(for: record) : rawCurrency
        let variance = cod["variance"] as? NSNumber
        let reconciledBy = (cod["reconciledBy"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return detailDisclosure(.collection, title: "DeliveryDetail_Collection", symbol: "banknote",
                                summary: deliveryEnumText(record.codStatus)) {
            dossierFact("Delivery_COD_Status", deliveryEnumText(record.codStatus))
            dossierFact("Delivery_COD_Expected", deliveryMoneyText(cod["expectedAmount"] as? NSNumber, currency: currency))
            dossierFact("Delivery_COD_Collected", deliveryMoneyText(cod["collectedAmount"] as? NSNumber, currency: currency))
            if let variance, abs(variance.doubleValue) > 0.001 {
                dossierFact("Delivery_Dossier_COD_Variance", deliveryMoneyText(variance, currency: currency))
            }
            if cod["collectedAt"] != nil {
                dossierFact("Delivery_Dossier_COD_CollectedAt", deliveryDateText(cod["collectedAt"]))
            }
            dossierFact("Delivery_COD_Handover", deliveryDateText(cod["handoverAt"]))
            dossierFact("Delivery_COD_Reconciled", deliveryDateText(cod["reconciledAt"]))
            if !reconciledBy.isEmpty {
                dossierFact("Delivery_Dossier_COD_ReconciledBy", reconciledBy, technical: true)
            }
        }
    }

    private func podSection(_ record: PPDeliveryRequestRecord) -> some View {
        let pod = deliveryDictionary(record.proofOfDelivery)
        let photoURLs = (pod["photoUrls"] as? [Any])?.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } ?? []
        let signatureURL = (pod["signatureUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let otpVerified = (pod["otpVerified"] as? Bool)
        return detailDisclosure(.proof, title: "Delivery_Dossier_POD", symbol: "checkmark.shield",
                                summary: deliveryEnumText(record.podStatus)) {
            dossierFact("Delivery_POD_Status", deliveryEnumText(record.podStatus))
            dossierFact("Delivery_POD_Completeness", deliveryEnumText(pod["evidenceCompleteness"] as? String ?? ""))
            dossierFact("Delivery_POD_Receiver", pod["receiverName"] as? String ?? "")
            dossierFact("Delivery_POD_Delivered_At", deliveryDateText(pod["deliveredAt"]))
            if let otpVerified {
                dossierFact("Delivery_Dossier_POD_OTP",
                            deliveryText(otpVerified ? "Delivery_Dossier_POD_OTPVerified" : "Delivery_Dossier_POD_OTPUnverified"))
            }
            dossierFact("Delivery_POD_Photos", deliveryNumber(photoURLs.count))
            if !photoURLs.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(deliveryText("Delivery_Dossier_POD_PhotosTitle"))
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.secondaryText)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(photoURLs, id: \.self) { urlString in
                                AdminRemoteImage(urlString: urlString, targetSize: CGSize(width: 96, height: 96))
                                    .frame(width: 96, height: 96)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }
                }
                .padding(.top, 4)
            }
            if !signatureURL.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(deliveryText("Delivery_Dossier_POD_Signature"))
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.secondaryText)
                    AdminRemoteImage(urlString: signatureURL, targetSize: CGSize(width: 220, height: 96))
                        .frame(maxWidth: 220, minHeight: 72, maxHeight: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(.top, 4)
            }
        }
    }

    private func progressSection(_ record: PPDeliveryRequestRecord) -> some View {
        detailDisclosure(.progress, title: "DeliveryDetail_Progress", symbol: "list.bullet.rectangle",
                         summary: deliveryStatusText(record.status)) {
            dossierFact("Delivery_Dimension_Job", deliveryEnumText(record.deliveryJobStatus))
            dossierFact("Delivery_Dimension_Carrier", deliveryEnumText(record.carrierAssignmentStatus))
            dossierFact("Delivery_Dimension_Driver", deliveryEnumText(record.driverAssignmentStatus))
            dossierFact("Delivery_Dimension_Route", deliveryEnumText(record.routeStatus))
            dossierFact("Delivery_Dimension_POD", deliveryEnumText(record.podStatus))
            dossierFact("Delivery_Dimension_COD", deliveryEnumText(record.codStatus))
            dossierFact("Delivery_Dimension_Return", deliveryEnumText(record.returnStatus))
        }
    }

    private func referencesSection(_ record: PPDeliveryRequestRecord) -> some View {
        detailDisclosure(.references, title: "DeliveryDetail_References", symbol: "number",
                         summary: deliveryText("DeliveryDetail_ReferencesCaption")) {
            dossierFact("DeliveryDetail_RequestID", record.requestID, technical: true)
            dossierFact("Delivery_Dossier_Order", record.orderID, technical: true)
            if !record.fulfillmentID.isEmpty {
                dossierFact("Delivery_Dossier_FulfillmentID", record.fulfillmentID, technical: true)
            }
            if !record.branchID.isEmpty {
                dossierFact("Delivery_Dossier_BranchID", record.branchID, technical: true)
            }
            dossierFact("Delivery_Dossier_Driver_UID", record.assignedDriverUID, technical: true)
            dossierFact("DeliveryDetail_Created", deliveryDateText(record.createdAt))
            dossierFact("DeliveryDetail_Updated", deliveryDateText(record.updatedAt))
        }
    }

    private func eventSection(_ rawEvents: [Any]) -> some View {
        let events = rawEvents.enumerated().map { index, raw -> DeliveryDetailEvent in
            let data = deliveryDictionary(raw)
            return DeliveryDetailEvent(id: data["id"] as? String ?? "event-\(index)", data: data)
        }
        return detailDisclosure(.activity, title: "DeliveryDetail_Activity", symbol: "clock.arrow.circlepath",
                                summary: deliveryFormat("DeliveryDetail_EventCount", deliveryNumber(events.count))) {
            if events.isEmpty {
                Text(deliveryText("Delivery_Events_Empty"))
                    .font(AdminType.body)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(events) { event in
                        eventRow(event.data)
                    }
                }
            }
        }
    }

    private func eventRow(_ event: [String: Any]) -> some View {
        let note = ((event["note"] as? String) ?? (event["reason"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let actorRole = (event["actorRole"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return HStack(alignment: .top, spacing: 12) {
            Circle().fill(AdminSurface.primary.opacity(0.65)).frame(width: 7, height: 7)
                .padding(.top, 7)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(deliveryEnumText(event["eventType"] as? String ?? "DELIVERY_EVENT"))
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(AdminSurface.primaryText)
                if let from = event["fromStatus"] as? String, !from.isEmpty {
                    Text(deliveryFormat("DeliveryDetail_FromState", deliveryEnumText(from)))
                        .font(AdminType.footnote)
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                if let to = event["toStatus"] as? String, !to.isEmpty {
                    Text(deliveryFormat("DeliveryDetail_ToState", deliveryEnumText(to)))
                        .font(AdminType.footnote)
                        .foregroundStyle(AdminSurface.secondaryText)
                }
                if !note.isEmpty {
                    Text(note)
                        .font(AdminType.footnote)
                        .foregroundStyle(AdminSurface.primaryText)
                }
                HStack(spacing: 6) {
                    Text(deliveryDateText(event["createdAt"]))
                        .font(AdminType.caption1)
                        .foregroundStyle(AdminSurface.secondaryText)
                    if !actorRole.isEmpty {
                        Text("·").foregroundStyle(AdminSurface.secondaryText)
                        Text(deliveryEnumText(actorRole))
                            .font(AdminType.captionBold)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func deliveryActionButton(_ action: PPDeliveryAllowedAction,
                                      enabled: Bool,
                                      perform: @escaping () -> Void) -> some View {
        let destructive = ["REJECT", "CANCEL", "FAIL"].contains(action.action)
        return Button(action: perform) {
            Text(deliveryCommandText(action.action))
                .font(AdminType.subheadlineBold)
                .foregroundStyle(destructive ? AdminSurface.danger : .white)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(destructive ? AdminSurface.danger.opacity(0.08) : AdminSurface.primary,
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(DeliveryCompanyCardButtonStyle())
        .disabled(!enabled || viewModel.isExecuting || viewModel.isLoadingDossier)
        .opacity((enabled && !viewModel.isExecuting && !viewModel.isLoadingDossier) ? 1 : 0.46)
    }
}

private struct SheetDismissButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1.0)
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

private struct SheetDismissButton: View {
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            ZStack {
                Circle()
                    .fill(AdminSurface.surface)
                    .overlay(
                        Circle()
                            .stroke(AdminSurface.hairline.opacity(0.55), lineWidth: 0.5)
                    )
                    .shadow(color: Color.black.opacity(0.06), radius: 6, y: 2)
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(AdminSurface.primaryText)
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(SheetDismissButtonStyle())
        .accessibilityLabel(deliveryText("Close"))
    }
}

struct DeliveryDriverPickerSheet: View {
    let action: PPDeliveryAllowedAction
    let currentDriverName: String
    let drivers: [PPDeliveryDriverRecord]
    let isExecuting: Bool
    let refresh: () -> Void
    let onSelect: (PPDeliveryDriverRecord) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isReplacement: Bool { action.action == "REASSIGN" }

    var body: some View {
        NavigationView {
            ZStack {
                AdminSurface.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        pickerHero
                        if drivers.isEmpty {
                            AdminEmptyStateView(
                                symbol: "person.2.slash",
                                title: deliveryText(isReplacement ? "DeliveryDetail_NoReplacement" : "DeliveryCompany_NoDrivers_Title"),
                                subtitle: deliveryText(isReplacement ? "DeliveryDetail_ReplacementEmptyHint" : "DeliveryCompany_NoDrivers_Subtitle")
                            )
                            .frame(minHeight: 180)
                            Button(deliveryText("DeliveryDetail_RefreshAction"), action: refresh)
                                .buttonStyle(.bordered)
                                .frame(minHeight: 44)
                                .disabled(isExecuting)
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(drivers, id: \.uid) { driver in
                                    driverChoice(driver)
                                }
                            }
                        }
                    }
                    .padding(18)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle(isReplacement ? deliveryText("DeliveryDetail_ChangeDriver") : deliveryCommandText(action.action))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetDismissButton { dismiss() }
                }
            }
        }
        .navigationViewStyle(.stack)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: Language.currentLanguageCode()))
        .multilineTextAlignment(.leading)
    }

    private var pickerHero: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(AdminSurface.hairline.opacity(0.42), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.07), radius: 22, y: 11)
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "person.crop.circle.badge.checkmark")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(AdminSurface.primary)
                    .frame(width: 52, height: 52)
                    .background(AdminSurface.primary.opacity(0.11), in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    Text(deliveryText(isReplacement ? "DeliveryDetail_ReplacementCandidates" : "Delivery_Assignment_Candidates"))
                        .font(AdminType.title2)
                        .foregroundColor(AdminSurface.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Text(isReplacement
                         ? deliveryFormat("DeliveryDetail_CurrentDriverFormat", "\u{2068}\(currentDriverName)\u{2069}")
                         : deliveryText("DeliveryCompany_SelectDriver"))
                        .font(AdminType.subheadline)
                        .foregroundColor(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
            }
            .padding(20)
        }
    }

    private func driverChoice(_ driver: PPDeliveryDriverRecord) -> some View {
        let accent: Color = driver.eligible ? AdminSurface.primary : .orange
        return Button {
            guard driver.eligible && !isExecuting else { return }
            if ["ACCEPT_AND_ASSIGN", "REASSIGN"].contains(action.action) {
                confirmDriverAssignment(driver)
            } else {
                onSelect(driver)
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(AdminSurface.surface)
                    .overlay {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(driver.eligible ? AdminSurface.hairline.opacity(0.42) : Color.orange.opacity(0.20), lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.06), radius: 18, y: 9)
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(accent)
                        .frame(width: 46, height: 46)
                        .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(driver.displayName)
                            .font(AdminType.headline)
                            .foregroundColor(AdminSurface.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(driver.eligible
                             ? deliveryText("Delivery_Driver_Eligible")
                             : driver.eligibilityReasonCodes.map(deliveryEnumText).joined(separator: " · "))
                            .font(AdminType.caption1)
                            .foregroundColor(driver.eligible ? .green : .orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                        Text(deliveryFormat("DeliveryCompany_Members_ActiveCount_Format", driver.activeDeliveryCount))
                            .font(AdminType.captionBold)
                            .foregroundColor(AdminSurface.secondaryText)
                        Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(accent)
                    }
                }
                .padding(16)
            }
        }
        .buttonStyle(DeliveryCompanyCardButtonStyle())
        .disabled(!driver.eligible || isExecuting)
        .opacity(driver.eligible ? 1 : 0.68)
        .accessibilityElement(children: .combine)
        .accessibilityHint(driver.eligible ? deliveryCommandText(action.action) : deliveryText("Delivery_Why_Unavailable"))
    }

    private func confirmDriverAssignment(_ driver: PPDeliveryDriverRecord) {
        guard driver.eligible && !isExecuting else { return }

        let title: String
        let confirmTitle: String
        let iconName: String

        if action.action == "ACCEPT_AND_ASSIGN" {
            title = deliveryText("DeliveryDetail_AcceptDelivery")
            confirmTitle = deliveryText("DeliveryDetail_AcceptDelivery")
            iconName = "person.crop.circle.badge.checkmark"
        } else {
            title = deliveryText("DeliveryDetail_ChangeDriver")
            confirmTitle = title
            iconName = "arrow.triangle.2.circlepath.circle.fill"
        }

        let replacementName = "\u{2068}\(driver.displayName)\u{2069}"
        let message = isReplacement
            ? deliveryFormat("DeliveryDetail_ChangeDriverConfirmation", "\u{2068}\(currentDriverName)\u{2069}", replacementName)
            : deliveryFormat("DeliveryDetail_AcceptDriverConfirmation", replacementName)
        let icon = UIImage(systemName: iconName) ?? UIImage(systemName: "checkmark.circle.fill")

        PPAlertHelper.showConfirmation(
            in: nil,
            title: title,
            subtitle: message,
            confirmButton: confirmTitle,
            cancelButton: deliveryText("Cancel"),
            icon: icon,
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                guard driver.eligible && !isExecuting else { return }
                onSelect(driver)
            },
            cancelBlock: nil
        )
    }
}

private struct DeliveryDriverDetailSheet: View {
    @ObservedObject var viewModel: DeliveryCommandCenterViewModel
    let driver: PPDeliveryDriverRecord
    let onDismiss: () -> Void

    private var effectiveDriver: PPDeliveryDriverRecord {
        viewModel.drivers.first(where: { $0.uid == driver.uid }) ?? driver
    }

    private var member: PPDeliveryCompanyMemberRecord? {
        viewModel.member(for: effectiveDriver.uid)
    }

    private var phone: String {
        let memberPhone = member?.phone.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return memberPhone.isEmpty ? effectiveDriver.phone : memberPhone
    }

    private var isAvailable: Bool {
        driverCanReceiveOffers(effectiveDriver, member: member)
    }

    var body: some View {
        VStack(spacing: 0) {
            sovereignHeaderBar

            ZStack {
                AdminSurface.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        profileHero
                        operationalSummary
                        identityCard
                        if let incident = viewModel.memberIncident ?? viewModel.commandIncident {
                            DeliveryIncidentPanel(incident: incident, retry: {
                                viewModel.load(refresh: true)
                            })
                        }
                        if let errorKey = viewModel.memberErrorKey {
                            Label(deliveryText(errorKey), systemImage: "exclamationmark.triangle.fill")
                                .font(AdminType.calloutBold)
                                .foregroundColor(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .accessibilityElement(children: .combine)
                        }
                        contactActions
                        acceptancePolicyCard
                        managementActions
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .padding(.bottom, 30)
                }
                .clipped()
                if viewModel.isExecuting {
                    AdminLoadingOverlay(message: deliveryText("Delivery_Command_Applying"))
                        .background(Color.black.opacity(0.08))
                        .accessibilityAddTraits(.isModal)
                }
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    private var sovereignHeaderBar: some View {
        HStack {
            Spacer()
            Text(deliveryText("Delivery_Driver_Profile_Title"))
                .font(AdminType.headline)
                .foregroundColor(AdminSurface.primaryText)
            Spacer()
        }
        .overlay(alignment: Language.isRTL() ? .trailing : .leading) {
            Button(action: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onDismiss()
            }) {
                Text(deliveryText("Close"))
                    .font(AdminType.calloutBold)
                    .foregroundColor(AdminSurface.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(AdminSurface.primary.opacity(0.08), in: Capsule())
                    .overlay(Capsule().stroke(AdminSurface.primary.opacity(0.20), lineWidth: 1.0))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .frame(height: 56)
        .background(AdminSurface.surface)
        .overlay(alignment: .bottom) {
            Divider().background(AdminSurface.hairline)
        }
        .shadow(color: Color.black.opacity(0.04), radius: 6, y: 3)
    }

    private func presentDriverCommandAlert(for pending: PendingDriverCommand) {
        let destructive = pending.action == "SUSPEND"
        let iconName = destructive ? "exclamationmark.triangle.fill" : "questionmark.circle.fill"
        let icon = UIImage(systemName: iconName)

        PPAlertHelper.showConfirmation(
            in: nil,
            title: deliveryText("Delivery_Confirm_Driver_Command"),
            subtitle: "\(effectiveDriver.displayName) · \(deliveryCommandText(pending.action))",
            confirmButton: deliveryText("Confirm"),
            cancelButton: deliveryText("Cancel"),
            icon: icon,
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                execute(pending)
            },
            cancelBlock: nil
        )
    }

    private func presentDriverDisableAlert() {
        PPAlertHelper.showConfirmation(
            in: nil,
            title: deliveryText("Delivery_Driver_Disable_Confirm_Title"),
            subtitle: deliveryText("Delivery_Driver_Disable_Confirm_Message"),
            confirmButton: deliveryText("Confirm"),
            cancelButton: deliveryText("Cancel"),
            icon: UIImage(systemName: "person.crop.circle.badge.minus"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                viewModel.disableDriver(effectiveDriver.uid) { succeeded in
                    Task { @MainActor in
                        if succeeded { onDismiss() }
                    }
                }
            },
            cancelBlock: nil
        )
    }

    private var profileHero: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay {
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .stroke(AdminSurface.hairline.opacity(0.42), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.07), radius: 24, y: 12)
            VStack(spacing: 10) {
                detailAvatar
                Text(effectiveDriver.displayName)
                    .font(AdminType.title)
                    .foregroundColor(AdminSurface.primaryText)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(deliveryText("Delivery_Driver_Role"))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.primary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 26)
                    .background(AdminSurface.primary.opacity(0.10), in: Capsule())
                Label(isAvailable
                      ? deliveryText("DeliveryCompany_Members_Available")
                      : deliveryText("DeliveryCompany_Members_Unavailable"),
                      systemImage: isAvailable ? "checkmark.circle.fill" : "pause.circle.fill")
                    .font(AdminType.captionBold)
                    .foregroundColor(isAvailable ? .green : .orange)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .padding(.horizontal, 18)
        }
    }

    @ViewBuilder
    private var detailAvatar: some View {
        if let rawURL = member?.photoURL,
           let url = URL(string: rawURL),
           !rawURL.isEmpty {
            AdminRemoteImage(
                url: url,
                contentMode: .fill,
                targetSize: CGSize(width: 84, height: 84),
                loading: { PPPeekabooAvatar(name: effectiveDriver.displayName) }
            ) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundColor(AdminSurface.primary)
            }
            .frame(width: 84, height: 84)
            .background(AdminSurface.primary.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .accessibilityHidden(true)
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 38, weight: .semibold))
                .foregroundColor(AdminSurface.primary)
                .frame(width: 84, height: 84)
                .background(AdminSurface.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 32, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    private var operationalSummary: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                metric(deliveryEnumText(effectiveDriver.presence), "Delivery_Driver_Presence")
                metric(deliveryEnumText(effectiveDriver.shiftStatus), "Delivery_Driver_Shift")
                metric("\(effectiveDriver.activeDeliveryCount)", "Delivery_Driver_Workload")
            }
            HStack(spacing: 10) {
                metric(deliveryText(effectiveDriver.canReceiveAssignments
                                    ? "Driver_Dispatcher_Assignments_Enabled" : "Driver_Dispatcher_Assignments_Paused"),
                       "Delivery_Driver_Assignments")
                metric(deliveryText(effectiveDriver.accountStatus.uppercased() == "ACTIVE"
                                    ? "Driver_Dispatcher_Account_Active" : "Driver_Dispatcher_Account_Restricted"),
                       "Delivery_Driver_Account")
            }
            if !isAvailable {
                Label(driverBlockerText(effectiveDriver, member: member), systemImage: "info.circle")
                    .font(AdminType.callout)
                    .foregroundColor(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
            }
        }
    }

    private func metric(_ value: String, _ titleKey: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(deliveryText(titleKey))
                .font(AdminType.caption2)
                .foregroundColor(AdminSurface.secondaryText)
            Text(value)
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.primaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
        .padding(.horizontal, 12)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var identityCard: some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 0) {
                Label(deliveryText("Delivery_Driver_Identity_Title"), systemImage: "person.text.rectangle")
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.primaryText)
                    .padding(.bottom, 12)
                    .accessibilityAddTraits(.isHeader)
                infoRow("Delivery_Driver_UID", effectiveDriver.uid, semanticLTR: true)
                Divider()
                infoRow("Delivery_Driver_Phone", phone.isEmpty ? deliveryText("Delivery_Not_Available") : phone,
                        semanticLTR: !phone.isEmpty)
                Divider()
                infoRow("Delivery_Driver_Email",
                        member?.email.isEmpty == false ? member?.email ?? "" : deliveryText("Delivery_Not_Available"),
                        semanticLTR: member?.email.isEmpty == false)
                Divider()
                infoRow("Delivery_Driver_Last_Seen",
                        member?.online == true
                            ? deliveryText("Delivery_Driver_Online")
                            : deliveryDateText(member?.lastSeenAt),
                        semanticLTR: false)
            }
            .padding(18)
        }
    }

    private func infoRow(_ titleKey: String, _ value: String, semanticLTR: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(deliveryText(titleKey))
                .font(AdminType.caption1)
                .foregroundColor(AdminSurface.secondaryText)
            Spacer(minLength: 12)
            Text(value)
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.primaryText)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
                .environment(\.layoutDirection, semanticLTR ? .leftToRight : (Language.isRTL() ? .rightToLeft : .leftToRight))
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var contactActions: some View {
        if !phone.isEmpty {
            Button(action: callDriver) {
                Label(deliveryText("Delivery_Driver_Call"), systemImage: "phone.fill")
                    .font(AdminType.subheadlineBold)
                    .foregroundColor(AdminSurface.primary)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(AdminSurface.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var acceptancePolicyCard: some View {
        let allowed = member?.canSelfAcceptOrders ?? effectiveDriver.canSelfAcceptOrders
        let canChange = member?.canManageSelfAcceptance == true
        return AdminCard {
            VStack(alignment: .leading, spacing: 12) {
                Label(deliveryText("Delivery_Driver_Acceptance_Title"), systemImage: "lock.shield")
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text(deliveryText(allowed ? "Delivery_Driver_Acceptance_Self" : "Delivery_Driver_Acceptance_Assigned"))
                    .font(AdminType.subheadlineBold)
                    .foregroundColor(AdminSurface.primaryText)
                Text(deliveryText(allowed ? "Delivery_Driver_Acceptance_Self_Detail" : "Delivery_Driver_Acceptance_Assigned_Detail"))
                    .font(AdminType.caption1)
                    .foregroundColor(AdminSurface.secondaryText)
                if canChange {
                    Button {
                        PPAlertHelper.showConfirmation(in: nil,
                            title: deliveryText("Delivery_Driver_Acceptance_Confirm_Title"),
                            subtitle: deliveryText(allowed ? "Delivery_Driver_Acceptance_Revoke_Confirm" : "Delivery_Driver_Acceptance_Grant_Confirm"),
                            confirmButton: deliveryText("Confirm"), cancelButton: deliveryText("Cancel"),
                            icon: UIImage(systemName: "lock.shield"),
                            confirmBlock: { _, didConfirm in
                                guard didConfirm else { return }
                                viewModel.setDriverSelfAcceptance(!allowed, driverUID: effectiveDriver.uid)
                            }, cancelBlock: nil)
                    } label: {
                        Label(deliveryText(allowed ? "Delivery_Driver_Acceptance_Revoke" : "Delivery_Driver_Acceptance_Grant"),
                              systemImage: allowed ? "lock" : "checkmark.shield")
                            .font(AdminType.subheadlineBold)
                            .foregroundColor(AdminSurface.primary)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .padding(.horizontal, 12)
                            .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isExecuting || (!allowed && member?.status.lowercased() != "active"))
                } else {
                    Text(deliveryText("Delivery_Driver_Acceptance_Managed"))
                        .font(AdminType.caption1)
                        .foregroundColor(AdminSurface.secondaryText)
                }
                if viewModel.memberConfirmationKey == "Delivery_Driver_Acceptance_Saved" {
                    Label(deliveryText("Delivery_Driver_Acceptance_Saved"), systemImage: "checkmark.circle.fill")
                        .font(AdminType.caption1)
                        .foregroundColor(.green)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .padding(18)
        }
    }

    @ViewBuilder
    private var managementActions: some View {
        if viewModel.canManageDrivers {
            AdminCard {
                VStack(alignment: .leading, spacing: 10) {
                    Label(deliveryText("Delivery_Driver_Management_Actions"), systemImage: "slider.horizontal.3")
                        .font(AdminType.headline)
                        .foregroundColor(AdminSurface.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    if effectiveDriver.accountStatus.uppercased() == "ACTIVE" {
                        Label(deliveryText("Delivery_Driver_Assignments"), systemImage: "shippingbox")
                            .font(AdminType.subheadlineBold)
                            .foregroundColor(AdminSurface.primaryText)
                        Text(deliveryText("Delivery_Driver_Assignment_Control_Subtitle"))
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                        managementButton(action: effectiveDriver.canReceiveAssignments ? "PAUSE" : "RESUME",
                                         destructive: false)
                        Divider().padding(.vertical, 4)
                        Label(deliveryText("Delivery_Driver_Account"), systemImage: "person.crop.circle")
                            .font(AdminType.subheadlineBold)
                            .foregroundColor(AdminSurface.primaryText)
                        Text(deliveryText("Delivery_Driver_Account_Control_Subtitle"))
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                        managementButton(action: "SUSPEND", destructive: true)
                    } else if effectiveDriver.accountStatus.uppercased() == "SUSPENDED" {
                        Label(deliveryText("Delivery_Driver_Account"), systemImage: "person.crop.circle")
                            .font(AdminType.subheadlineBold)
                            .foregroundColor(AdminSurface.primaryText)
                        Text(deliveryText("Delivery_Driver_Account_Control_Subtitle"))
                            .font(AdminType.caption1)
                            .foregroundColor(AdminSurface.secondaryText)
                        managementButton(action: "REACTIVATE", destructive: false)
                    }
                    if member?.status.lowercased() == "active" {
                        Divider().padding(.vertical, 2)
                        Button {
                            presentDriverDisableAlert()
                        } label: {
                            Label(deliveryText("Delivery_Driver_Disable_Membership"), systemImage: "person.crop.circle.badge.minus")
                                .font(AdminType.subheadlineBold)
                                .foregroundColor(.red)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
            }
        }
    }

    private func managementButton(action: String, destructive: Bool) -> some View {
        Button {
            let pending = PendingDriverCommand(action: action, driver: effectiveDriver)
            presentDriverCommandAlert(for: pending)
        } label: {
            Label(deliveryCommandText(action), systemImage: driverActionSymbol(action))
                .font(AdminType.subheadlineBold)
                .foregroundColor(destructive ? .red : .white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(destructive ? Color.red.opacity(0.09) : AdminSurface.primary,
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isExecuting)
    }

    private func execute(_ pending: PendingDriverCommand) {
        viewModel.executeDriver(pending) { succeeded in
            Task { @MainActor in
                if succeeded { onDismiss() }
            }
        }
    }

    private func callDriver() {
        let allowed = CharacterSet(charactersIn: "+0123456789")
        let normalized = phone.unicodeScalars.filter { allowed.contains($0) }.map(String.init).joined()
        guard !normalized.isEmpty, let url = URL(string: "tel://\(normalized)") else { return }
        UIApplication.shared.open(url)
    }

    private func driverActionSymbol(_ action: String) -> String {
        switch action {
        case "PAUSE": return "pause.fill"
        case "RESUME": return "play.fill"
        case "SUSPEND": return "exclamationmark.octagon.fill"
        case "REACTIVATE": return "arrow.counterclockwise.circle.fill"
        default: return "bolt.fill"
        }
    }
}

private struct DeliveryDriverInviteSheet: View {
    @ObservedObject var viewModel: DeliveryCommandCenterViewModel
    let onDismiss: () -> Void
    @State private var identifier = ""
    @FocusState private var identifierFocused: Bool

    private var canSubmit: Bool {
        !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !viewModel.isExecuting
    }

    var body: some View {
        NavigationView {
            ZStack {
                AdminSurface.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        inviteHero
                        AdminCard {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(deliveryText("Delivery_Driver_Invite_Identity_Title"))
                                    .font(AdminType.headline)
                                    .foregroundColor(AdminSurface.primaryText)
                                    .accessibilityAddTraits(.isHeader)
                                TextField(deliveryText("Delivery_Driver_Invite_Placeholder"), text: $identifier)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled(true)
                                    .focused($identifierFocused)
                                    .submitLabel(.done)
                                    .onSubmit(submit)
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 54)
                                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                                            .stroke(identifierFocused ? AdminSurface.primary : AdminSurface.hairline.opacity(0.65),
                                                    lineWidth: identifierFocused ? 1.5 : 0.5)
                                    }
                                Text(deliveryText("Delivery_Driver_Invite_Identity_Help"))
                                    .font(AdminType.caption1)
                                    .foregroundColor(AdminSurface.secondaryText)
                            }
                            .padding(18)
                        }
                        AdminCard {
                            HStack(spacing: 12) {
                                Image(systemName: "car.fill")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundColor(AdminSurface.primary)
                                    .frame(width: 42, height: 42)
                                    .background(AdminSurface.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(deliveryText("Delivery_Driver_Invite_Role_Title"))
                                        .font(AdminType.caption1)
                                        .foregroundColor(AdminSurface.secondaryText)
                                    Text(deliveryText("Delivery_Driver_Role"))
                                        .font(AdminType.headline)
                                        .foregroundColor(AdminSurface.primaryText)
                                }
                                Spacer()
                                Image(systemName: "lock.fill")
                                    .foregroundColor(AdminSurface.secondaryText)
                            }
                            .padding(18)
                        }
                        if let incident = viewModel.memberIncident {
                            DeliveryIncidentPanel(incident: incident, retry: nil)
                        }
                        if let errorKey = viewModel.memberErrorKey {
                            Label(deliveryText(errorKey), systemImage: "exclamationmark.triangle.fill")
                                .font(AdminType.calloutBold)
                                .foregroundColor(.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .accessibilityElement(children: .combine)
                        }
                        Button(action: submit) {
                            Label(deliveryText("Delivery_Driver_Invite_Action"), systemImage: "person.badge.plus")
                                .font(AdminType.subheadlineBold)
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity, minHeight: 56)
                                .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSubmit)
                        .opacity(canSubmit ? 1 : 0.45)
                    }
                    .padding(18)
                    .padding(.bottom, 30)
                }
                if viewModel.isExecuting {
                    AdminLoadingOverlay(message: deliveryText("Delivery_Command_Applying"))
                        .background(Color.black.opacity(0.08))
                        .accessibilityAddTraits(.isModal)
                }
            }
            .navigationTitle(deliveryText("Delivery_Driver_Invite_Title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetDismissButton(action: onDismiss)
                }
            }
        }
        .onAppear { identifierFocused = true }
    }

    private var inviteHero: some View {
        ZStack(alignment: .topTrailing) {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay {
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .stroke(AdminSurface.hairline.opacity(0.42), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.07), radius: 22, y: 11)
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "person.badge.plus")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(AdminSurface.primary)
                    .frame(width: 54, height: 54)
                    .background(AdminSurface.primary.opacity(0.11), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    Text(deliveryText("Delivery_Driver_Invite_Title"))
                        .font(AdminType.title2)
                        .foregroundColor(AdminSurface.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Text(deliveryText("Delivery_Driver_Invite_Subtitle"))
                        .font(AdminType.subheadline)
                        .foregroundColor(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
            }
            .padding(20)
        }
    }

    private func submit() {
        guard canSubmit else { return }
        identifierFocused = false
        viewModel.inviteDriver(identifier: identifier) { succeeded in
            Task { @MainActor in
                if succeeded { onDismiss() }
            }
        }
    }
}

private func deliveryCommandText(_ action: String) -> String {
    switch action.uppercased() {
    case "ACCEPT_AND_ASSIGN": return deliveryText("DeliveryDetail_AcceptDelivery")
    case "ACCEPT": return deliveryText("Delivery_Command_Accept")
    case "REJECT": return deliveryText("Delivery_Command_Reject")
    case "ASSIGN": return deliveryText("Delivery_Command_Assign")
    case "REASSIGN": return deliveryText("Delivery_Command_Reassign")
    case "PICK_UP": return deliveryText("Delivery_Command_Pickup")
    case "START_TRANSIT": return deliveryText("Delivery_Command_Start_Transit")
    case "COMPLETE": return deliveryText("Delivery_Command_Complete")
    case "CANCEL": return deliveryText("Delivery_Command_Cancel")
    case "FAIL": return deliveryText("Delivery_Command_Fail")
    case "RECONCILE_COD": return deliveryText("Delivery_Command_Reconcile_COD")
    case "PAUSE": return deliveryText("Delivery_Driver_Pause")
    case "RESUME": return deliveryText("Delivery_Driver_Resume")
    case "SUSPEND": return deliveryText("Delivery_Driver_Suspend")
    case "REACTIVATE": return deliveryText("Delivery_Driver_Reactivate")
    default: return deliveryText("Delivery_Actions")
    }
}

private func deliveryCommandConfirmationTitle(_ action: String) -> String {
    switch action.uppercased() {
    case "ACCEPT": return deliveryText("DeliveryCompany_Confirm_Accept_Title")
    case "REJECT": return deliveryText("DeliveryCompany_Confirm_Reject_Title")
    case "COMPLETE": return deliveryText("DeliveryCompany_Confirm_Complete_Title")
    case "CANCEL": return deliveryText("DeliveryCompany_Confirm_Cancel_Title")
    default: return deliveryText("Delivery_Confirm_Command")
    }
}

private func deliveryCommandConfirmationMessage(_ action: String) -> String {
    switch action.uppercased() {
    case "ACCEPT": return deliveryText("DeliveryCompany_Confirm_Accept_Message")
    case "COMPLETE": return deliveryText("DeliveryCompany_Confirm_Complete_Message")
    default: return deliveryCommandText(action)
    }
}

private func deliveryFunnelLabel(_ key: String) -> String {
    switch key {
    case "totalRegistered": return deliveryText("Delivery_Funnel_Total")
    case "active": return deliveryText("Delivery_Funnel_Active")
    case "onShift": return deliveryText("Delivery_Funnel_On_Shift")
    case "online": return deliveryText("Delivery_Funnel_Online")
    case "locationFresh": return deliveryText("Delivery_Funnel_Location_Fresh")
    case "zoneEligible": return deliveryText("Delivery_Funnel_Zone_Eligible")
    case "capacityAvailable": return deliveryText("Delivery_Funnel_Capacity")
    case "eligibleNow": return deliveryText("Delivery_Funnel_Eligible_Now")
    default: return deliveryEnumText(key)
    }
}

private func deliveryFreshnessText(_ snapshot: PPDeliveryCommandCenterSnapshot) -> String {
    let projection = deliveryDictionary(snapshot.projection)
    guard let generatedAt = projection["generatedAt"] else { return deliveryText("Delivery_Freshness_Unknown") }
    return "\(deliveryText("Delivery_Freshness_Generated")) \(deliveryDateText(generatedAt))"
}

private struct DeliveryCompanyCardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Category-Defining Driver Task SwiftUI Card (NextGen V7)

public struct PPDriverTaskCardModel: Equatable {
    public let taskId: String
    public let authority: String
    public let rawOrderNumber: String
    public let orderNumberIsolated: String
    public let status: String
    public let statusText: String
    public let statusColor: Color
    public let pickupTitle: String
    public let pickupAddress: String
    public let dropoffTitle: String
    public let dropoffAddress: String
    public let customerName: String
    public let isMine: Bool
    public let isFocused: Bool
    public let isDetail: Bool
    public let cashRequired: Bool
    public let cashCollected: Bool
    public let cashAmountText: String?
    public let actionLabel: String

    public init(from task: [String: Any], focused: Bool, detail: Bool) {
        self.taskId = (task["taskId"] as? String) ?? ""
        self.authority = (task["authority"] as? String) ?? ""

        let num = (task["orderNumber"] as? String) ?? ""
        self.rawOrderNumber = num
        self.orderNumberIsolated = num.isEmpty ? deliveryText("Driver_Delivery") : "\u{2066}#\(num)\u{2069}"

        let rawStatus = (task["status"] as? String) ?? ""
        self.status = rawStatus

        let statusKeys: [String: String] = [
            "delivery_requested": "Driver_Status_New",
            "accepted_by_company": "Driver_Status_New",
            "delivery_assigned": "Driver_Status_Handover",
            "awaiting_handover": "Driver_Status_Pickup",
            "assigned_to_driver": "Driver_Status_Pickup",
            "handed_over": "Driver_Status_Collected",
            "picked_up": "Driver_Status_Collected",
            "in_transit": "Driver_Status_Transit",
            "delivered": "Driver_Status_Delivered",
            "payment_pending": "Driver_Status_Payment",
            "payment_confirmed": "Driver_Status_Paid",
            "completed": "Driver_Status_Complete",
            "cancelled": "Driver_Status_Cancelled",
            "failed": "Driver_Status_Attention",
            "returned": "Driver_Status_Returned",
            "rejected": "Driver_Status_Cancelled"
        ]
        let stKey = statusKeys[rawStatus] ?? "Driver_Status_Updated"
        self.statusText = deliveryText(stKey)

        switch rawStatus.lowercased() {
        case "delivered", "completed", "payment_confirmed":
            self.statusColor = AdminSurface.emerald
        case "in_transit", "handed_over", "picked_up":
            self.statusColor = Color(red: 0.18, green: 0.48, blue: 0.96)
        case "delivery_assigned", "awaiting_handover", "assigned_to_driver", "delivery_requested", "payment_pending":
            self.statusColor = AdminSurface.amber
        case "cancelled", "failed", "rejected", "returned":
            self.statusColor = AdminSurface.crimson
        default:
            self.statusColor = AdminSurface.primary
        }

        let pickupDict = deliveryDictionary(task["pickup"])
        let dropoffDict = deliveryDictionary(task["dropoff"])
        self.pickupTitle = deliveryText("Driver_Pickup")
        self.pickupAddress = PPDriverTaskCardModel.formatAddress(pickupDict)
        self.dropoffTitle = deliveryText("Driver_Dropoff")
        self.dropoffAddress = PPDriverTaskCardModel.formatAddress(dropoffDict)

        self.isMine = (task["mine"] as? Bool) ?? ((task["mine"] as? NSNumber)?.boolValue ?? false)
        self.customerName = self.isMine ? ((task["customerName"] as? String) ?? "") : ""
        self.isFocused = focused
        self.isDetail = detail

        let cashDict = deliveryDictionary(task["cash"])
        let req = (cashDict["required"] as? Bool) ?? ((cashDict["required"] as? NSNumber)?.boolValue ?? false)
        let col = (cashDict["collected"] as? Bool) ?? ((cashDict["collected"] as? NSNumber)?.boolValue ?? false)
        self.cashRequired = req
        self.cashCollected = col

        if req && !col {
            let amount = cashDict["amount"] as? NSNumber
            let currency = (cashDict["currency"] as? String) ?? ""
            if let amount = amount, !currency.isEmpty {
                let formatter = NumberFormatter()
                formatter.locale = Locale(identifier: Language.currentLanguageCode())
                formatter.numberStyle = .currency
                formatter.currencyCode = currency
                let formatted = formatter.string(from: amount) ?? "\(amount) \(currency)"
                self.cashAmountText = deliveryFormat("Driver_Cash_Format", formatted)
            } else {
                self.cashAmountText = deliveryText("Driver_Cash_Unavailable")
            }
        } else {
            self.cashAmountText = nil
        }

        let actions = (task["actions"] as? [String]) ?? []
        let nextAction = actions.first ?? ""
        if focused && isMine && !nextAction.isEmpty {
            let actionKey: String
            switch nextAction.uppercased() {
            case "CLAIM": actionKey = "Driver_Action_Claim"
            case "PICK_UP": actionKey = "Driver_Action_Pickup"
            case "START_TRANSIT": actionKey = "Driver_Action_Transit"
            case "DELIVER": actionKey = "Driver_Action_Deliver"
            case "CONFIRM_PAYMENT": actionKey = "Driver_Action_Cash"
            case "COMPLETE": actionKey = "Driver_Action_Complete"
            default: actionKey = "Driver_Open"
            }
            self.actionLabel = deliveryFormat("Driver_Review_Next_Format", deliveryText(actionKey))
        } else {
            self.actionLabel = deliveryText("Driver_Open")
        }
    }

    private static func formatAddress(_ address: [String: Any]) -> String {
        for key in ["formattedAddress", "fullAddress", "address", "addressLine1", "label"] {
            if let str = address[key] as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return str
            }
        }
        var parts: [String] = []
        for key in ["buildingNumber", "streetName", "street", "zoneNumber", "area", "city"] {
            if let str = address[key] as? String, !str.isEmpty, !parts.contains(str) {
                parts.append(str)
            } else if let num = address[key] as? NSNumber {
                let s = num.stringValue
                if !s.isEmpty && !parts.contains(s) { parts.append(s) }
            }
        }
        return parts.isEmpty ? deliveryText("Driver_Address_Pending") : parts.joined(separator: " · ")
    }
}

public struct PPDriverTaskSwiftUICardView: View {
    public let model: PPDriverTaskCardModel
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: PPDriverTaskCardModel) {
        self.model = model
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: model.isDetail ? 16 : 10) {
            VStack(alignment: .leading, spacing: 7) {
                Text(model.orderNumberIsolated)
                    .font(AdminType.title3Bold)
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Image(systemName: model.status == "completed" ? "checkmark.circle.fill" : "circle.fill")
                        .foregroundStyle(model.statusColor)
                        .font(.system(size: 13))
                        .accessibilityHidden(true)
                    Text(model.statusText)
                        .font(AdminType.captionBold)
                        .foregroundStyle(AdminSurface.primaryText)
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 9)
                .background(model.statusColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }
            Rectangle().fill(AdminSurface.hairline.opacity(0.4)).frame(height: 1)
            routeStop(number: "01", title: model.pickupTitle, address: model.pickupAddress, symbol: "shippingbox", tint: AdminSurface.primary)
            Rectangle()
                .fill(AdminSurface.hairline)
                .frame(width: 2, height: 10)
                .padding(.leading, 16)
                .accessibilityHidden(true)
            routeStop(number: "02", title: model.dropoffTitle, address: model.dropoffAddress, symbol: "mappin.and.ellipse", tint: AdminSurface.emerald)
            if model.cashRequired && !model.cashCollected, let cashText = model.cashAmountText {
                cashVaultCard(cashText)
            }
            if !model.isMine {
                Label(deliveryText("Driver_Private_Until_Claim"), systemImage: "lock.shield")
                    .font(AdminType.footnote)
                    .foregroundStyle(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.isMine && !model.customerName.isEmpty {
                Label(model.customerName, systemImage: "person.crop.circle")
                    .font(AdminType.footnote)
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !model.isDetail { actionDockRow }
        }
        .padding(model.isDetail ? 18 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AdminSurface.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(AdminSurface.hairline.opacity(0.28), lineWidth: 1))
        .overlay(alignment: .leading) {
            if model.isFocused {
                RoundedRectangle(cornerRadius: 2).fill(AdminSurface.primary).frame(width: 3).padding(.vertical, 12)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint(model.isDetail ? "" : model.actionLabel)
    }

    private func routeStop(number: String, title: String, address: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 11) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                Text(number).font(.system(size: 10, weight: .medium, design: .monospaced))
            }
            .foregroundStyle(tint)
            .frame(width: 34, height: 42)
            .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(AdminType.captionBold).foregroundStyle(AdminSurface.secondaryText)
                Text(address).font(model.isDetail ? AdminType.headline : AdminType.body)
                    .foregroundStyle(AdminSurface.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func cashVaultCard(_ cashText: String) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(AdminSurface.amber.opacity(0.18))
                    .frame(width: 36, height: 36)
                Image(systemName: "banknote.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(AdminSurface.amber)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(deliveryText("Driver_Status_Payment"))
                    .font(AdminType.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(AdminSurface.secondaryText)

                Text(cashText)
                    .font(AdminType.title3Bold)
                    .monospacedDigit()
                    .foregroundStyle(AdminSurface.primaryText)
            }

            Spacer()

            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(AdminSurface.amber.opacity(0.85))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14))
    }

    private var actionDockRow: some View {
        HStack {
            HStack(spacing: 7) {
                if model.isFocused && model.isMine {
                    Circle()
                        .fill(AdminSurface.primary)
                        .frame(width: 7, height: 7)
                }
                Text(model.actionLabel)
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(AdminSurface.primary)
            }

            Spacer()

            Image(systemName: layoutDirection == .rightToLeft ? "chevron.left" : "chevron.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(AdminSurface.primary)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12))
    }

    private var accessibilitySummary: String {
        var items = [
            model.orderNumberIsolated,
            model.statusText,
            model.pickupTitle,
            model.pickupAddress,
            model.dropoffTitle,
            model.dropoffAddress
        ]
        if let cash = model.cashAmountText {
            items.append(cash)
        }
        if !model.customerName.isEmpty {
            items.append(model.customerName)
        }
        return items.joined(separator: ", ")
    }
}

// MARK: - Category-Defining PPDriverTaskCellBridge

@MainActor
@objc(PPDriverTaskCellBridge)
public final class PPDriverTaskCellBridge: NSObject {
    @objc public static func configure(cell: UITableViewCell,
                                       task: [String: Any],
                                       focused: Bool,
                                       detail: Bool) {
        cell.backgroundColor = .clear
        cell.selectionStyle = .none
        let model = PPDriverTaskCardModel(from: task, focused: focused, detail: detail)
        if #available(iOS 16.0, *) {
            cell.contentConfiguration = UIHostingConfiguration {
                PPDriverTaskSwiftUICardView(model: model)
            }
            .margins(.horizontal, 16)
            .margins(.vertical, 6)
        }
    }
}
