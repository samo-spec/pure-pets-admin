//
//  FulfillmentListView.swift
//  PurePetsAdmin
//
//  Flagship Fulfillment Orders Command Center.
//  Reimagined from absolute first principles:
//  - Executive Holographic Telemetry Cockpit (SLA urgency, floor prep, fleet dispatch, settled GMV)
//  - Spatial Workflow Pipeline Rail with real-time micro-counters
//  - Category-Defining Hero Order Cards with visual product strips, SLA timers, & zero-latency quick actions
//  - Interactive Order Dossier & Inspection Suite with 5-stage visual stepper, live event stream, customer blueprint, & financial matrix
//  - Privileged Admin Override Modal with mandatory audit reasons, notes, & customer notification controls
//  - Multi-dimensional Omni-search and scope filters
//

import SwiftUI
import UIKit
import FirebaseFirestore
import FirebaseAuth

// MARK: - Sendable Conformance

extension PPFulfillmentRecord: @unchecked Sendable {}

// MARK: - Design Tokens & Aesthetics

private enum FulfillmentTokens {
    static let primary = AdminSurface.primary
    static let primarySoft = AdminSurface.primarySoft
    static let canvas = AdminSurface.background
    static let surface = AdminSurface.surface
    static let surfaceSecondary = Color(uiColor: .ppSecondarySurface)
    static let hairline = AdminSurface.hairline
    static let inkPrimary = AdminSurface.primaryText
    static let inkSecondary = AdminSurface.secondaryText
    static let inkTertiary = Color(uiColor: .ppTextTertiary)

    // Vibrant Semantic Tones — Strictly Aligned with iOS PPOrderStatusAppearance
    static let amber = Color(red: 1.0, green: 0.624, blue: 0.039) // Apple System Orange/Amber #FF9F0A (Placed / Pending)
    static let amberSoft = Color(red: 1.0, green: 0.624, blue: 0.039).opacity(0.12)
    static let blue = Color(red: 0.0, green: 0.478, blue: 1.0)     // Apple System Blue #007AFF (Confirmed / Paid)
    static let blueSoft = Color(red: 0.0, green: 0.478, blue: 1.0).opacity(0.12)
    static let indigo = Color(red: 0.345, green: 0.337, blue: 0.839) // Apple System Indigo #5856D6 (Preparing / Ready)
    static let indigoSoft = Color(red: 0.345, green: 0.337, blue: 0.839).opacity(0.12)
    static let purple = Color(red: 0.686, green: 0.322, blue: 0.871) // Apple System Purple/Violet #AF52DE (Assigned / In Transit)
    static let purpleSoft = Color(red: 0.686, green: 0.322, blue: 0.871).opacity(0.12)
    static let emerald = Color(red: 0.204, green: 0.780, blue: 0.349) // Apple System Green #34C759 (Delivered / Completed)
    static let emeraldSoft = Color(red: 0.204, green: 0.780, blue: 0.349).opacity(0.12)
    static let crimson = Color(red: 1.0, green: 0.271, blue: 0.227) // Apple System Red #FF453A (Cancelled / Delayed / Returned)
    static let crimsonSoft = Color(red: 1.0, green: 0.271, blue: 0.227).opacity(0.12)
    static let neutral = Color(red: 0.557, green: 0.557, blue: 0.576) // Apple System Gray #8E8E93 (Neutral / Hold)
    static let neutralSoft = Color(red: 0.557, green: 0.557, blue: 0.576).opacity(0.12)

    static let cornerSmall: CGFloat = 10
    static let cornerMedium: CGFloat = 16
    static let cornerCard: CGFloat = 22
    static let cornerHero: CGFloat = 26
    static let touchTarget: CGFloat = 44
}

// MARK: - Lifecycle Stages

enum FulfillmentStage: String, CaseIterable, Identifiable, Sendable {
    case all = "all"
    case newRequests = "new_requests"
    case preparing = "preparing"
    case ready = "ready"
    case inTransit = "in_transit"
    case delivered = "delivered"
    case completed = "completed"
    case exceptions = "exceptions"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all:
            return Language.get("Fulfillment_Stage_All", alter: "الكل")
        case .newRequests:
            return Language.get("Fulfillment_Status_NewRequest", alter: "جديدة")
        case .preparing:
            return Language.get("Fulfillment_Status_Preparing", alter: "قيد التجهيز")
        case .ready:
            return Language.get("Fulfillment_Status_ReadyForPickup", alter: "جاهزة للشحن")
        case .inTransit:
            return Language.get("Fulfillment_Status_InTransit", alter: "في التوصيل")
        case .delivered:
            return Language.get("Fulfillment_Status_Delivered", alter: "تم التسليم")
        case .completed:
            return Language.get("Fulfillment_Status_Completed", alter: "مكتملة")
        case .exceptions:
            return Language.get("Fulfillment_Status_Cancelled", alter: "ملغاة ومسترجعة")
        }
    }

    var symbol: String {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .newRequests: return "bell.badge.fill"
        case .preparing: return "gearshape.2.fill"
        case .ready: return "shippingbox.fill"
        case .inTransit: return "box.truck.badge.clock.fill"
        case .delivered: return "house.fill"
        case .completed: return "checkmark.seal.fill"
        case .exceptions: return "exclamationmark.triangle.fill"
        }
    }

    var tone: Color {
        switch self {
        case .all: return FulfillmentTokens.primary
        case .newRequests: return FulfillmentTokens.amber
        case .preparing: return FulfillmentTokens.blue
        case .ready: return FulfillmentTokens.indigo
        case .inTransit: return Color.purple
        case .delivered: return FulfillmentTokens.emerald
        case .completed: return FulfillmentTokens.emerald
        case .exceptions: return FulfillmentTokens.crimson
        }
    }

    func matches(_ rawStatus: String?) -> Bool {
        if self == .all { return true }
        let norm = (rawStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch self {
        case .all:
            return true
        case .newRequests:
            return norm == "new_request" || norm == "pending"
        case .preparing:
            return norm == "accepted" || norm == "preparing" || norm == "processing" || norm == "in_progress"
        case .ready:
            return norm == "ready_for_pickup" || norm == "delivery_requested"
        case .inTransit:
            return norm == "delivery_assigned" || norm == "awaiting_handover" || norm == "handed_over" || norm == "picked_up" || norm == "in_transit"
        case .delivered:
            return norm == "delivered" || norm == "payment_pending" || norm == "payment_confirmed"
        case .completed:
            return norm == "completed"
        case .exceptions:
            return norm == "cancelled" || norm == "rejected" || norm == "failed" || norm == "returned"
        }
    }
}

// MARK: - Sort Options

enum FulfillmentSortOption: String, CaseIterable, Identifiable {
    case newest = "newest"
    case urgentFirst = "urgent_first"
    case highestValue = "highest_value"
    case oldest = "oldest"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newest: return Language.get("Fulfillment_Sort_Newest", alter: "الأحدث أولاً")
        case .urgentFirst: return Language.get("Fulfillment_Sort_Urgent", alter: "الأكثر إلحاحاً (SLA)")
        case .highestValue: return Language.get("Fulfillment_Sort_HighestValue", alter: "الأعلى قيمة")
        case .oldest: return Language.get("Fulfillment_Sort_Oldest", alter: "الأقدم أولاً")
        }
    }
}

// MARK: - Data Models

struct FulfillmentItemSnapshot: Identifiable, Sendable {
    let id: String
    let title: String
    let quantity: Int
    let unitPrice: Double
    let totalPrice: Double
    let imageURL: URL?
    let variantOptions: String?

    init(raw: [String: Any], index: Int) {
        let rawID = raw["itemId"] as? String ?? raw["productId"] as? String ?? raw["id"] as? String ?? "\(index)"
        self.id = rawID
        self.title = raw["name"] as? String ?? raw["title"] as? String ?? raw["productName"] as? String ?? "عنصر \(index + 1)"
        self.quantity = max(1, (raw["quantity"] as? NSNumber)?.intValue ?? (raw["count"] as? NSNumber)?.intValue ?? 1)
        self.unitPrice = (raw["unitPrice"] as? NSNumber)?.doubleValue ?? (raw["price"] as? NSNumber)?.doubleValue ?? 0.0
        self.totalPrice = (raw["totalPrice"] as? NSNumber)?.doubleValue ?? (Double(quantity) * unitPrice)

        if let imgStr = raw["image"] as? String ?? raw["imageUrl"] as? String ?? raw["photo"] as? String,
           let url = URL(string: imgStr), !imgStr.isEmpty {
            self.imageURL = url
        } else {
            self.imageURL = nil
        }

        var opts: [String] = []
        if let color = raw["color"] as? String, !color.isEmpty { opts.append(color) }
        if let size = raw["size"] as? String, !size.isEmpty { opts.append(size) }
        if let weight = raw["weight"] as? String, !weight.isEmpty { opts.append(weight) }
        self.variantOptions = opts.isEmpty ? nil : opts.joined(separator: " • ")
    }
}

struct FulfillmentRecordSnapshot: Identifiable, Sendable {
    let id: String
    let rawRecord: PPFulfillmentRecord
    let parentOrderID: String
    let parentOrderNumber: String
    let customerID: String
    let customerName: String
    let customerPhone: String?
    let deliveryAddress: String?
    let ownerID: String
    let ownerType: String
    let storeName: String
    let fulfillmentMode: String
    let status: String
    let deliveryCompanyID: String
    let driverID: String
    let deliveryStatus: String?
    let driverName: String?
    let driverPhone: String?
    let items: [FulfillmentItemSnapshot]
    let subtotal: Double
    let deliveryFee: Double?
    let platformCommission: Double
    let providerNet: Double
    let currency: String
    let createdAt: Date?
    let updatedAt: Date?
    let isPlatformOwned: Bool

    init(record: PPFulfillmentRecord) {
        self.rawRecord = record
        self.id = record.fulfillmentID ?? ""
        self.parentOrderID = record.parentOrderID ?? ""
        let orderNum = record.parentOrderNumber ?? ""
        self.parentOrderNumber = orderNum.isEmpty ? (record.fulfillmentID ?? "-") : orderNum
        self.customerID = record.customerID ?? record.parentUserId ?? ""
        let cust = record.customerName ?? ""
        self.customerName = cust.isEmpty ? Language.get("Fulfillment_UnknownCustomer", alter: "عميل بطلب مباشر") : cust
        self.customerPhone = record.customerPhone
        self.deliveryAddress = record.deliveryAddress
        let rawOwnerID = record.ownerID ?? ""
        self.ownerID = rawOwnerID
        let rawOwnerType = (record.ownerType ?? "").lowercased()
        self.ownerType = rawOwnerType.isEmpty ? "platform" : rawOwnerType
        if record.ownerType == "platform" {
            self.storeName = Language.get("Fulfillment_Mode_Platform", alter: "مستودع المنصة")
        } else {
            let fallbackPartner = Language.get("Fulfillment_Mode_Partner", alter: "متجر شريك")
            self.storeName = rawOwnerID.count > 15 ? fallbackPartner : (rawOwnerID.isEmpty ? fallbackPartner : rawOwnerID)
        }
        self.fulfillmentMode = record.fulfillmentMode ?? "standard"
        self.status = (record.status ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.deliveryCompanyID = record.deliveryCompanyID
        self.deliveryStatus = record.deliveryStatus.isEmpty ? nil : record.deliveryStatus
        self.driverID = record.deliveryUserID
        self.driverName = record.deliveryUserName.isEmpty ? nil : record.deliveryUserName
        self.driverPhone = record.deliveryUserPhone.isEmpty ? nil : record.deliveryUserPhone

        var parsedItems: [FulfillmentItemSnapshot] = []
        if let rawItems = record.items as? [[String: Any]] {
            for (idx, it) in rawItems.enumerated() {
                parsedItems.append(FulfillmentItemSnapshot(raw: it, index: idx))
            }
        }
        self.items = parsedItems

        let moneyDict = record.money ?? [:]
        self.subtotal = (moneyDict["subtotal"] as? NSNumber)?.doubleValue ?? 0.0
        self.deliveryFee = record.parentDeliveryFee?.doubleValue
        self.platformCommission = (moneyDict["platformCommission"] as? NSNumber)?.doubleValue ?? 0.0
        // A real zero is valid (for example a fully discounted child). Only a
        // missing legacy field falls back; never reinterpret zero as absent.
        self.providerNet = (moneyDict["providerNet"] as? NSNumber)?.doubleValue ?? subtotal
        self.currency = moneyDict["currency"] as? String ?? "QAR"
        self.createdAt = record.createdAt
        self.updatedAt = record.updatedAt
        self.isPlatformOwned = (record.ownerType == "platform" || (record.ownerID ?? "").isEmpty)
    }

    var stage: FulfillmentStage {
        for s in FulfillmentStage.allCases where s != .all {
            if s.matches(status) { return s }
        }
        return .newRequests
    }

    var displayStatus: String {
        switch status {
        case "new_request": return Language.get("Fulfillment_Status_NewRequest", alter: "طلب جديد")
        case "pending": return Language.get("Fulfillment_Status_Pending", alter: "قيد الانتظار")
        case "accepted": return Language.get("Fulfillment_Status_Accepted", alter: "تم القبول")
        case "preparing", "processing", "in_progress": return Language.get("Fulfillment_Status_Preparing", alter: "قيد التجهيز")
        case "ready_for_pickup": return Language.get("Fulfillment_Status_ReadyForPickup", alter: "جاهز للاستلام")
        case "delivery_requested": return Language.get("Fulfillment_Status_DeliveryRequested", alter: "تم طلب التوصيل")
        case "delivery_assigned": return Language.get("Fulfillment_Status_DeliveryAssigned", alter: "تم تعيين مندوب")
        case "awaiting_handover": return Language.get("Fulfillment_Status_AwaitingHandover", alter: "بانتظار التسليم")
        case "handed_over": return Language.get("Fulfillment_Status_HandedOver", alter: "تم التسليم للمندوب")
        case "picked_up": return Language.get("Fulfillment_Status_PickedUp", alter: "تم الاستلام")
        case "in_transit": return Language.get("Fulfillment_Status_InTransit", alter: "في الطريق")
        case "delivered": return Language.get("Fulfillment_Status_Delivered", alter: "تم التوصيل")
        case "payment_pending": return Language.get("Fulfillment_Status_PaymentPending", alter: "بانتظار الدفع")
        case "payment_confirmed": return Language.get("Fulfillment_Status_PaymentConfirmed", alter: "تم تأكيد الدفع")
        case "completed": return Language.get("Fulfillment_Status_Completed", alter: "مكتمل")
        case "cancelled": return Language.get("Fulfillment_Status_Cancelled", alter: "ملغي")
        case "rejected": return Language.get("Fulfillment_Status_Rejected", alter: "مرفوض")
        case "failed": return Language.get("Fulfillment_Status_Failed", alter: "متعذر")
        case "returned": return Language.get("Fulfillment_Status_Returned", alter: "مرتجع")
        default: return status.capitalized
        }
    }

    var statusTone: Color {
        let key = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        // Cancelled / Delayed / Returned / Failed / Rejected -> System Red (#FF453A)
        case "delivery_cancelled", "cancelled", "canceled", "abandoned",
             "returned_to_store", "returned", "refunded", "partially_refunded",
             "delivery_delayed", "delivery_failed", "failed", "rejected", "declined", "expired", "voided", "error":
            return FulfillmentTokens.crimson

        // Delivered / Completed -> System Green (#34C759)
        case "completed", "fulfilled", "closed", "delivered":
            return FulfillmentTokens.emerald

        // Assigned / In Transit / Out for Delivery / Shipped / Handed Over / Picked Up -> System Violet (#AF52DE)
        case "picked_up", "in_transit", "out_for_delivery", "on_the_way", "shipped", "shipping", "handed_over",
             "delivery_partner_assigned", "delivery_assigned", "awaiting_handover", "accepted_by_company", "assigned_to_driver":
            return FulfillmentTokens.purple

        // Ready / Preparing / Accepted -> System Indigo (#5856D6)
        case "ready_for_delivery", "ready_to_ship", "delivery_requested", "delivery_reassigned", "ready_for_pickup", "ready",
             "preparing_for_shipment", "processing", "preparing", "packed", "start_preparing", "accepted", "in_progress":
            return FulfillmentTokens.indigo

        // Confirmed / Paid -> System Blue (#007AFF)
        case "confirmed", "paid", "payment_confirmed", "payment_verified", "payment_collected", "success", "approved", "captured", "authorized", "verified":
            return FulfillmentTokens.blue

        // Placed / Pending / New Request -> System Amber (#FF9F0A)
        case "pending", "placed", "created", "new_request", "waiting", "payment_pending", "pending_review", "pending_collection":
            return FulfillmentTokens.amber

        default:
            return FulfillmentTokens.neutral
        }
    }

    var statusSymbol: String {
        switch status {
        case "new_request", "pending": return "bell.fill"
        case "accepted": return "hand.thumbsup.fill"
        case "preparing", "processing", "in_progress": return "gearshape.2.fill"
        case "ready_for_pickup": return "shippingbox.fill"
        case "delivery_requested", "delivery_assigned": return "person.badge.shield.checkmark.fill"
        case "in_transit", "handed_over", "picked_up": return "box.truck.badge.clock.fill"
        case "delivered", "payment_confirmed": return "house.fill"
        case "completed": return "checkmark.seal.fill"
        case "cancelled", "rejected", "failed", "returned": return "xmark.circle.fill"
        default: return "circle.fill"
        }
    }

    var isSLAUrgent: Bool {
        guard (status == "new_request" || status == "pending"), let created = createdAt else { return false }
        return Date().timeIntervalSince(created) > (30 * 60) // > 30 minutes
    }

    var elapsedFormatted: String {
        guard let date = createdAt ?? updatedAt else { return "-" }
        let diff = Date().timeIntervalSince(date)
        if diff < 60 { return Language.get("Time_JustNow", alter: "الآن") }
        let mins = Int(diff / 60)
        if mins < 60 { return "\(mins) \(Language.get("Time_Minutes_Ago", alter: "د"))" }
        let hours = Int(mins / 60)
        if hours < 24 { return "\(hours) \(Language.get("Time_Hours_Ago", alter: "س"))" }
        let days = Int(hours / 24)
        return "\(days) \(Language.get("Time_Days_Ago", alter: "ي"))"
    }

    var nextQuickAction: (title: String, targetStatus: String, providerAction: String, symbol: String)? {
        guard PPFulfillmentService.shared().canAdminOverride() else { return nil }
        // Display aliases and incomplete ownership must never authorize a command.
        let isOfficial = PPFulfillmentService.isOfficialPlatformFulfillment(rawRecord)
        guard isOfficial || (ownerType == "partner" && !ownerID.isEmpty) else { return nil }
        let action: (title: String, targetStatus: String, providerAction: String, symbol: String)
        switch status {
        case "new_request":
            action = (Language.get("Fulfillment_Quick_Accept", alter: "قبول الطلب"), "accepted", "accept", "checkmark.circle.fill")
        case "accepted":
            action = (Language.get("Fulfillment_Quick_Prepare", alter: "بدء التجهيز"), "preparing", "start_preparing", "gearshape.fill")
        case "preparing":
            action = (Language.get("Fulfillment_Quick_Ready", alter: "جاهز للشحن"), "ready_for_pickup", "mark_ready", "shippingbox.fill")
        case "ready_for_pickup":
            action = (Language.get("Fulfillment_Quick_Request_Delivery", alter: "طلب مندوب"), "delivery_requested", "request_delivery", "paperplane.fill")
        default:
            return nil
        }
        if isOfficial {
            guard PPFulfillmentService.availableOfficialActions(forStatus: status).contains(action.providerAction) else { return nil }
        } else {
            guard PPFulfillmentService.allowedOverrideTargets(forStatus: status).contains(action.targetStatus) else { return nil }
        }
        return action
    }
}

struct FulfillmentEventSnapshot: Identifiable, Sendable {
    let id: String
    let eventType: String
    let actorUID: String?
    let actorRole: String?
    let note: String?
    let fromStatus: String?
    let toStatus: String?
    let timestamp: Date?

    init(dict: [String: Any], docID: String) {
        self.id = docID
        let metadata = dict["metadata"] as? [String: Any] ?? [:]
        self.eventType = dict["action"] as? String ?? dict["eventType"] as? String ?? dict["type"] as? String ?? "event"
        self.actorUID = dict["actorUserId"] as? String ?? dict["actorUid"] as? String ?? dict["actorId"] as? String ?? dict["uid"] as? String
        self.actorRole = dict["actorType"] as? String ?? dict["actorRole"] as? String ?? dict["role"] as? String
        self.note = metadata["note"] as? String ?? metadata["reason"] as? String ?? dict["note"] as? String ?? dict["reason"] as? String
        self.fromStatus = dict["fromStatus"] as? String ?? dict["previousStatus"] as? String
        self.toStatus = dict["toStatus"] as? String ?? dict["targetStatus"] as? String ?? dict["status"] as? String
        let createdAt = dict["createdAt"] ?? dict["timestamp"]
        if let ts = createdAt as? Timestamp {
            self.timestamp = ts.dateValue()
        } else if let dt = createdAt as? Date {
            self.timestamp = dt
        } else {
            self.timestamp = nil
        }
    }
    var displayAction: String {
        let clean = eventType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isRTL = Language.isRTL()
        switch clean {
        case "created", "fulfillment_created":
            return Language.get("Fulfillment_Event_Created", alter: isRTL ? "إنشاء سجل التنفيذ" : "Fulfillment created")
        case "status_changed":
            return Language.get("Fulfillment_Event_StatusChanged", alter: isRTL ? "تحديث حالة التنفيذ" : "Status changed")
        case "payment_confirmed":
            return Language.get("Fulfillment_Event_PaymentConfirmed", alter: isRTL ? "تأكيد الدفع" : "Payment confirmed")
        case "accept":
            return Language.get("Fulfillment_Quick_Accept", alter: isRTL ? "قبول الطلب" : "Accept order")
        case "start_preparing":
            return Language.get("Fulfillment_Quick_Prepare", alter: isRTL ? "بدء التجهيز" : "Start preparing")
        case "mark_ready", "ready_for_pickup":
            return Language.get("Fulfillment_Quick_Ready", alter: isRTL ? "تأكيد الجاهزية للشحن" : "Ready for pickup")
        case "request_delivery":
            return Language.get("Fulfillment_Quick_Request_Delivery", alter: isRTL ? "طلب مندوب توصيل" : "Request delivery")
        case "reject":
            return Language.get("Fulfillment_Status_Rejected", alter: isRTL ? "رفض الطلب" : "Reject order")
        case "cancel_request":
            return Language.get("Fulfillment_Status_Cancelled", alter: isRTL ? "إلغاء الطلب" : "Cancel order")
        case "confirm_handover", "handed_over":
            return Language.get("Fulfillment_Status_HandedOver", alter: isRTL ? "تأكيد التسليم للمندوب" : "Handed over to driver")
        case "order_accept_delivery":
            return Language.get("Fulfillment_Event_AcceptDelivery", alter: isRTL ? "قبول مهمة التوصيل" : "Delivery accepted")
        case "order_confirm_handover":
            return Language.get("Fulfillment_Event_ConfirmHandover", alter: isRTL ? "تأكيد استلام الشحنة" : "Handover confirmed")
        case "order_mark_shipped":
            return Language.get("Fulfillment_Event_MarkShipped", alter: isRTL ? "استلام الشحنة من المتجر" : "Order shipped / picked up")
        case "order_mark_in_transit":
            return Language.get("Fulfillment_Event_MarkInTransit", alter: isRTL ? "بدء النقل (في الطريق)" : "In transit")
        case "order_mark_delivered":
            return Language.get("Fulfillment_Event_MarkDelivered", alter: isRTL ? "تأكيد التوصيل للعميل" : "Delivered to customer")
        case "order_collect_payment":
            return Language.get("Fulfillment_Event_CollectPayment", alter: isRTL ? "تحصيل الدفع عند الاستلام" : "Payment collected")
        case "order_mark_completed":
            return Language.get("Fulfillment_Event_MarkCompleted", alter: isRTL ? "إكمال الطلب والتوصيل" : "Order completed")
        case "order_cancel_delivery":
            return Language.get("Fulfillment_Event_CancelDelivery", alter: isRTL ? "إلغاء مهمة التوصيل" : "Delivery cancelled")
        case "order_cancel":
            return Language.get("Fulfillment_Status_Cancelled", alter: isRTL ? "إلغاء الطلب" : "Order cancelled")
        case "admin_override", "fulfillment_admin_override":
            return Language.get("Fulfillment_Admin_Override_Title", alter: isRTL ? "تعديل الحالة الإداري" : "Admin override")
        default:
            if clean.hasPrefix("official_fulfillment_initialized_") {
                let suffix = clean.replacingOccurrences(of: "official_fulfillment_initialized_", with: "")
                return isRTL ? "بدء التنفيذ الرسمي: \(suffix)" : "Official fulfillment initialized: \(suffix)"
            }
            return clean.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    var displayActorRole: String? {
        guard let actorRole, !actorRole.isEmpty else { return nil }
        let clean = actorRole.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isRTL = Language.isRTL()
        switch clean {
        case "platform_admin", "admin":
            return Language.get("Fulfillment_Actor_Admin", alter: isRTL ? "إدارة المنصة" : "Platform Admin")
        case "platform_staff":
            return Language.get("Fulfillment_Actor_PlatformStaff", alter: isRTL ? "موظف المنصة" : "Platform Staff")
        case "staff":
            return Language.get("Fulfillment_Actor_Staff", alter: isRTL ? "الموظف" : "Staff")
        case "delivery", "driver":
            return Language.get("Fulfillment_Actor_Delivery", alter: isRTL ? "مندوب التوصيل" : "Delivery Driver")
        case "provider":
            return Language.get("Fulfillment_Actor_Provider", alter: isRTL ? "المتجر" : "Provider / Store")
        case "system":
            return Language.get("Fulfillment_Actor_System", alter: isRTL ? "النظام" : "System")
        case "customer":
            return Language.get("Fulfillment_Actor_Customer", alter: isRTL ? "العميل" : "Customer")
        default:
            return clean.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    var displayNote: String? {
        guard let note, !note.isEmpty else { return nil }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let isRTL = Language.isRTL()
        if trimmed.hasPrefix("Driver task:") {
            let task = trimmed.replacingOccurrences(of: "Driver task:", with: "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            switch task {
            case "COMPLETE":
                return isRTL ? "مهمة السائق: إكمال الطلب" : "Driver task: Complete order"
            case "CONFIRM_PAYMENT":
                return isRTL ? "مهمة السائق: تحصيل الدفع" : "Driver task: Confirm payment"
            case "DELIVER":
                return isRTL ? "مهمة السائق: تسليم الشحنة" : "Driver task: Deliver to customer"
            case "START_TRANSIT":
                return isRTL ? "مهمة السائق: بدء النقل" : "Driver task: Start transit"
            case "PICK_UP", "PICKUP":
                return isRTL ? "مهمة السائق: استلام الشحنة" : "Driver task: Pick up package"
            default:
                return isRTL ? "مهمة السائق: \(task)" : "Driver task: \(task)"
            }
        }
        if trimmed == "Staff accepted delivery and assigned an eligible driver." {
            return isRTL ? "تم قبول مهمة التوصيل وتعيين مندوب مؤهل." : "Staff accepted delivery and assigned an eligible driver."
        }
        return trimmed
    }

}

struct FulfillmentCockpitMetrics: Sendable {
    let actionRequiredCount: Int
    let inPreparationCount: Int
    let inTransitCount: Int
    let completedCount: Int
    let completedProviderNet: Double
    let slaUrgentCount: Int
}

/// Keeps transport errors out of the presentation contract while preserving the
/// one recovery case that must rebind to an authoritative server snapshot.
enum FulfillmentOverrideCommitResult: Sendable {
    case succeeded
    case conflict(requiresLiveRecordReload: Bool)
    case denied
    case blocked(String)
    case invalid
    case failed
    case stale

    static func from(error: Error) -> Self {
        var currentError: NSError? = error as NSError
        var isConcurrencyConflict = false
        var isStatusChangedConflict = false

        for _ in 0..<4 {
            guard let candidate = currentError else { break }
            if candidate.domain == "PPFulfillmentService", candidate.code == 418 {
                return .blocked(candidate.localizedDescription)
            }
            if candidate.domain == "com.firebase.functions" {
                switch candidate.code {
                case 7, 16: // permission-denied, unauthenticated
                    return .denied
                case 6, 9, 10: // already-exists, failed-precondition, aborted
                    isConcurrencyConflict = true
                    let message = candidate.localizedDescription.lowercased()
                    if message.contains("fulfillment status changed") {
                        isStatusChangedConflict = true
                    }
                case 3, 5: // invalid-argument, not-found
                    return .invalid
                default:
                    break
                }
            }
            currentError = candidate.userInfo[NSUnderlyingErrorKey] as? NSError
        }

        if isConcurrencyConflict {
            return .conflict(requiresLiveRecordReload: isStatusChangedConflict)
        }
        return .failed
    }
}

struct FulfillmentRecoveryOrderSnapshot: Identifiable, Sendable {
    let id: String
    let orderNumber: String
    let reason: String

    init?(dictionary: NSDictionary) {
        guard let id = dictionary["orderID"] as? String, !id.isEmpty else { return nil }
        self.id = id
        let number = dictionary["orderNumber"] as? String ?? ""
        self.orderNumber = number.isEmpty ? id : number
        self.reason = dictionary["reason"] as? String ?? "invalid_link"
    }
}

// MARK: - Fulfillment List ViewModel

@MainActor
final class FulfillmentListViewModel: ObservableObject {
    @Published private(set) var records: [FulfillmentRecordSnapshot] = []
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isFromCache: Bool = true
    @Published private(set) var isPartialRead = false
    @Published private(set) var queueReadFailed = false
    @Published private(set) var recoveryOrders: [FulfillmentRecoveryOrderSnapshot] = []
    @Published private(set) var isCheckingRecovery = false
    @Published private(set) var recoveryError: String?
    @Published private(set) var recoveryCheckLimited = false
    @Published var errorMessage: String?
    @Published private(set) var queueErrorMessage: String?
    @Published var selectedStage: FulfillmentStage = .all
    @Published var searchText: String = ""
    @Published var onlySLAUrgent: Bool = false
    @Published var selectedMode: String = "all" // "all", "platform", "partner"
    @Published var sortOption: FulfillmentSortOption = .newest
    @Published var isSubmittingAction: Bool = false
    @Published var actionSuccessToast: String?
    @Published private(set) var actionProgressMessage: String?
    @Published private(set) var confirmedRecord: FulfillmentRecordSnapshot?
    @Published private(set) var hasQuickActionRetry = false
    private var retryableQuickAction: (FulfillmentRecordSnapshot, String, String?)?
    private var selectingPickupStore = false

    private struct CommandEnvelope {
        let id: String
        var accepted = false
    }

    private struct CommandReceipt: Sendable {
        let isOk: Bool
        let fulfillmentID: String?
        let commandId: String?
        let toStatus: String?

        init(dictionary: [AnyHashable: Any]?) {
            self.isOk = dictionary?["ok"] as? Bool == true
            self.fulfillmentID = dictionary?["fulfillmentID"] as? String
            self.commandId = dictionary?["commandId"] as? String
            self.toStatus = dictionary?["toStatus"] as? String
        }
    }
    // One stable ID per exact payload for this screen/session. Transport failures
    // retain the envelope; an accepted command retries only its server readback.
    private var commands: [[String]: CommandEnvelope] = [:]
    private var actionAttempt = UUID()

    private var listener: (any ListenerRegistration)?
    private var listenerGeneration = UUID()
    private var refreshCompletion: CheckedContinuation<Void, Never>?

    var hasActiveFilters: Bool {
        selectedStage != .all || onlySLAUrgent || selectedMode != "all" ||
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var queueStatusTitle: String {
        if isLoading { return Language.get("Fulfillment_Connecting", alter: nil) }
        if queueReadFailed { return Language.get("Fulfillment_ReadFailed", alter: nil) }
        if isPartialRead { return Language.get("Fulfillment_Partial", alter: nil) }
        return Language.get(isFromCache ? "Fulfillment_Cached_Pulse" : "Fulfillment_Live_Pulse", alter: nil)
    }

    func clearFilters() {
        selectedStage = .all
        onlySLAUrgent = false
        selectedMode = "all"
        searchText = ""
    }

    var filteredRecords: [FulfillmentRecordSnapshot] {
        var result = records

        // Stage filter
        if selectedStage != .all {
            result = result.filter { selectedStage.matches($0.status) }
        }

        // SLA Urgent toggle
        if onlySLAUrgent {
            result = result.filter { $0.isSLAUrgent }
        }

        // Fulfillment Mode
        if selectedMode == "platform" {
            result = result.filter { $0.isPlatformOwned }
        } else if selectedMode == "partner" {
            result = result.filter { !$0.isPlatformOwned }
        }

        // Search query
        if !searchText.isEmpty {
            let q = searchText.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            result = result.filter { r in
                r.parentOrderNumber.lowercased().contains(q) ||
                r.id.lowercased().contains(q) ||
                r.customerName.lowercased().contains(q) ||
                r.storeName.lowercased().contains(q) ||
                r.items.contains(where: { $0.title.lowercased().contains(q) })
            }
        }

        // Sorting
        switch sortOption {
        case .newest:
            result.sort { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        case .oldest:
            result.sort { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
        case .urgentFirst:
            result.sort { lhs, rhs in
                if lhs.isSLAUrgent != rhs.isSLAUrgent { return lhs.isSLAUrgent && !rhs.isSLAUrgent }
                return (lhs.createdAt ?? .distantPast) < (rhs.createdAt ?? .distantPast)
            }
        case .highestValue:
            result.sort { $0.providerNet > $1.providerNet }
        }

        return result
    }

    var metrics: FulfillmentCockpitMetrics {
        var actionReq = 0
        var inPrep = 0
        var inTransit = 0
        var comp = 0
        var totalVal = 0.0
        var urgent = 0

        for r in records {
            if FulfillmentStage.newRequests.matches(r.status) {
                actionReq += 1
            } else if FulfillmentStage.preparing.matches(r.status) || FulfillmentStage.ready.matches(r.status) {
                inPrep += 1
            } else if FulfillmentStage.inTransit.matches(r.status) || FulfillmentStage.delivered.matches(r.status) {
                inTransit += 1
            } else if FulfillmentStage.completed.matches(r.status) {
                comp += 1
                // The bounded visible queue is not an accounting settlement report.
                if r.currency == "QAR" { totalVal += r.providerNet }
            }

            if r.isSLAUrgent { urgent += 1 }
        }

        return FulfillmentCockpitMetrics(
            actionRequiredCount: actionReq,
            inPreparationCount: inPrep,
            inTransitCount: inTransit,
            completedCount: comp,
            completedProviderNet: totalVal,
            slaUrgentCount: urgent
        )
    }

    static func isAuthorityLoss(_ error: Error) -> Bool {
        let ns = error as NSError
        return (ns.domain == "PPFulfillmentService" && [410, 411, 412].contains(ns.code)) ||
            ((ns.domain == "FIRFirestoreErrorDomain" || ns.domain == "com.firebase.firestore") && [7, 16].contains(ns.code))
    }

    static func userFriendlyErrorMessage(_ error: Error) -> String {
        let ns = error as NSError
        // Service errors already carry the localized message for the failed
        // operation. Keep write denial distinct from queue read permissions.
        if ns.domain == "PPFulfillmentService" {
            return ns.localizedDescription
        }
        if ns.domain == "FIRFirestoreErrorDomain" && ns.code == 7 {
            return Language.get("PPOrder_Error_NoReadPermission", alter: "ليست لديك صلاحية لعرض سجلات الطلبات ضمن النطاق.")
        }
        if ns.domain == "FIRFunctionsErrorDomain" && (ns.code == 7 || ns.localizedDescription.lowercased().contains("permission")) {
            return Language.get("Fulfillment_OverridePermissionDenied", alter: "ليست لديك صلاحية إدارة المدفوعات اللازمة لتنفيذ هذا الإجراء.")
        }
        if ns.code == 410 {
            return Language.get("PPOrder_Error_NoReadPermission", alter: "ليست لديك صلاحية لعرض سجلات الطلبات ضمن النطاق.")
        }
        if ns.code == 411 {
            return Language.get("PPOrder_Error_MissingReadScope", alter: "لا يحتوي حساب الموظف على نطاق فرع أو منطقة معتمد لسجلات الطلبات.")
        }
        if ns.localizedDescription == "Missing or insufficient permissions." {
            return Language.get("PPOrder_Error_NoReadPermission", alter: "ليست لديك صلاحية لعرض سجلات الطلبات ضمن النطاق.")
        }
        return error.localizedDescription
    }

    func startListening() {
        guard listener == nil else { return }
        isLoading = true
        isPartialRead = false
        queueReadFailed = false
        isFromCache = true
        queueErrorMessage = nil
        let generation = UUID()
        listenerGeneration = generation

        listener = PPFulfillmentService.shared().observeFulfillments { [weak self] rawRecords, fromCache, error in
            Task { @MainActor in
                guard let self = self, self.listenerGeneration == generation else { return }
                self.isLoading = false
                self.isFromCache = fromCache

                if let error = error {
                    self.isPartialRead = PPFulfillmentService.isPartialReadError(error)
                    self.queueReadFailed = !self.isPartialRead
                    // Partial callbacks contain only successful authorized shards. Never
                    // retain records from a failed/revoked shard or a previous session.
                    self.records = self.isPartialRead
                        ? (rawRecords ?? []).map { FulfillmentRecordSnapshot(record: $0) }
                        : []
                    self.queueErrorMessage = Self.userFriendlyErrorMessage(error)
                } else {
                    self.isPartialRead = false
                    self.queueReadFailed = false
                    self.queueErrorMessage = nil
                    self.records = (rawRecords ?? []).map { FulfillmentRecordSnapshot(record: $0) }
                }
                if let error, Self.isAuthorityLoss(error) {
                    self.recoveryOrders = []
                    self.commands.removeAll()
                    self.retryableQuickAction = nil
                    self.hasQuickActionRetry = false
                }
                self.finishRefresh()
            }
        }
        checkRecoveryOrders(generation: generation)
    }

    private func checkRecoveryOrders(generation: UUID) {
        recoveryOrders = []
        recoveryError = nil
        recoveryCheckLimited = false
        guard PPPaymentManagementService.shared().currentAdminCanViewPayments() else {
            isCheckingRecovery = false
            return
        }
        isCheckingRecovery = true
        PPFulfillmentService.shared().fetchRecoveryOrders { [weak self] rows, limited, error in
            let snapshots = (rows ?? []).compactMap { FulfillmentRecoveryOrderSnapshot(dictionary: $0 as NSDictionary) }
            Task { @MainActor in
                guard let self, self.listenerGeneration == generation else { return }
                self.isCheckingRecovery = false
                self.recoveryCheckLimited = limited
                self.recoveryOrders = snapshots
                self.recoveryError = error.map(Self.userFriendlyErrorMessage)
            }
        }
    }

    func refresh() async {
        stopListening()
        await withCheckedContinuation { continuation in
            refreshCompletion = continuation
            startListening()
        }
    }

    private func finishRefresh() {
        let completion = refreshCompletion
        refreshCompletion = nil
        completion?.resume()
    }

    func stopListening() {
        listenerGeneration = UUID()
        listener?.remove()
        listener = nil
        isLoading = false
        isCheckingRecovery = false
        finishRefresh()
    }

    func reload() {
        stopListening()
        startListening()
    }

    func count(for stage: FulfillmentStage) -> Int {
        if stage == .all { return records.count }
        return records.filter { stage.matches($0.status) }.count
    }

    // MARK: - Actions

    func quickAdvance(record: FulfillmentRecordSnapshot, targetStatus: String,
                      pickupBranchID: String? = nil, pickupSelectionResolved: Bool = false) {
        guard !isSubmittingAction, !selectingPickupStore,
              let action = record.nextQuickAction,
              action.targetStatus == targetStatus else { return }
        if action.providerAction == "request_delivery", !pickupSelectionResolved,
           PPFulfillmentService.isOfficialPlatformFulfillment(record.rawRecord) {
            selectingPickupStore = true
            PPDeliveryPickupStoreViewController.present(for: record.rawRecord, from: nil) { [weak self] branchID, confirmed in
                guard let self else { return }
                self.selectingPickupStore = false
                guard confirmed else { return }
                self.quickAdvance(record: record, targetStatus: targetStatus,
                                  pickupBranchID: branchID, pickupSelectionResolved: true)
            }
            return
        }
        retryableQuickAction = (record, targetStatus, pickupBranchID)
        hasQuickActionRetry = false
        let note = String(format: Language.get("Fulfillment_Quick_Audit_Note", alter: "إجراء موظف من تطبيق الإدارة: %@"), action.title)
        let key = [Auth.auth().currentUser?.uid ?? "", record.id, record.status, targetStatus, "quick", note, pickupBranchID ?? ""]
        let cmdID = commands[key]?.id ?? "cmd_\(UUID().uuidString)"
        commands[key] = commands[key] ?? CommandEnvelope(id: cmdID)
        beginAction()
        let attempt = actionAttempt
        if commands[key]?.accepted == true {
            confirmCommand(key: key, attempt: attempt, targetStatus: targetStatus, completion: nil)
            return
        }
        let completed: ([AnyHashable: Any]?, Error?) -> Void = { [weak self] rawResult, error in
            let receipt = CommandReceipt(dictionary: rawResult)
            Task { @MainActor in
                self?.receiveCommand(receipt, error: error, key: key, attempt: attempt,
                                     targetStatus: targetStatus, completion: nil)
            }
        }
        if PPFulfillmentService.isOfficialPlatformFulfillment(record.rawRecord) {
            PPFulfillmentService.shared().transitionOfficialFulfillment(
                record.rawRecord, expectedStatus: record.status, action: action.providerAction,
                note: note, pickupBranchID: pickupBranchID, commandID: cmdID, completion: completed
            )
        } else {
            PPFulfillmentService.shared().adminOverride(
                record.id, expectedStatus: record.status, targetStatus: targetStatus,
                reason: note, note: note, notify: true, commandID: cmdID, completion: completed
            )
        }
    }

    func retryLastQuickAction() {
        guard let (record, target, branchID) = retryableQuickAction else { return }
        quickAdvance(record: record, targetStatus: target, pickupBranchID: branchID, pickupSelectionResolved: true)
    }

    func executeAdminOverride(
        record: FulfillmentRecordSnapshot,
        expectedStatus: String,
        targetStatus: String,
        reason: String,
        note: String?,
        notify: Bool,
        pickupBranchID: String? = nil,
        pickupSelectionResolved: Bool = false,
        completion: @escaping @Sendable (FulfillmentOverrideCommitResult) -> Void
    ) {
        guard !isSubmittingAction, !selectingPickupStore else { completion(.failed); return }
        let baseKey = [Auth.auth().currentUser?.uid ?? "", record.id, expectedStatus,
                       targetStatus, "override", reason, note ?? "", String(notify)]
        if targetStatus == "delivery_requested", !pickupSelectionResolved,
           let retainedKey = commands.keys.first(where: { Array($0.dropLast()) == baseKey }) {
            // A timeout may hide an accepted command. Retry its reviewed payload
            // without reopening a status-sensitive picker or choosing a new store.
            let retainedBranch = retainedKey.last.flatMap { $0.isEmpty ? nil : $0 }
            executeAdminOverride(record: record, expectedStatus: expectedStatus, targetStatus: targetStatus,
                reason: reason, note: note, notify: notify, pickupBranchID: retainedBranch,
                pickupSelectionResolved: true, completion: completion)
            return
        }
        if targetStatus == "delivery_requested", !pickupSelectionResolved,
           PPFulfillmentService.isOfficialPlatformFulfillment(record.rawRecord) {
            selectingPickupStore = true
            PPDeliveryPickupStoreViewController.present(for: record.rawRecord, from: nil) { [weak self] branchID, confirmed in
                guard let self else { completion(.failed); return }
                self.selectingPickupStore = false
                guard confirmed else { completion(.failed); return }
                self.executeAdminOverride(record: record, expectedStatus: expectedStatus, targetStatus: targetStatus,
                    reason: reason, note: note, notify: notify, pickupBranchID: branchID,
                    pickupSelectionResolved: true, completion: completion)
            }
            return
        }
        retryableQuickAction = nil
        hasQuickActionRetry = false
        let key = baseKey + [pickupBranchID ?? ""]
        let cmdID = commands[key]?.id ?? "override_\(UUID().uuidString)"
        commands[key] = commands[key] ?? CommandEnvelope(id: cmdID)
        beginAction(completion: completion)
        let attempt = actionAttempt
        if commands[key]?.accepted == true {
            confirmCommand(key: key, attempt: attempt, targetStatus: targetStatus, completion: completion)
            return
        }
        PPFulfillmentService.shared().adminOverride(
            record.id, expectedStatus: expectedStatus, targetStatus: targetStatus,
            reason: reason, note: note, notify: notify, pickupBranchID: pickupBranchID, commandID: cmdID
        ) { [weak self] rawResult, error in
            let receipt = CommandReceipt(dictionary: rawResult)
            Task { @MainActor in
                self?.receiveCommand(receipt, error: error, key: key, attempt: attempt,
                                     targetStatus: targetStatus, completion: completion)
            }
        }
    }

    private func beginAction(completion: (@Sendable (FulfillmentOverrideCommitResult) -> Void)? = nil) {
        isSubmittingAction = true
        errorMessage = nil
        actionSuccessToast = nil
        confirmedRecord = nil
        actionAttempt = UUID()
        actionProgressMessage = Language.get("Fulfillment_Command_Sending", alter: "جارٍ إرسال الإجراء…")
        let attempt = actionAttempt
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self] in
            guard let self, self.actionAttempt == attempt, self.isSubmittingAction else { return }
            self.finishAction(.stale, completion: completion)
        }
    }

    private func receiveCommand(_ receipt: CommandReceipt, error: Error?, key: [String], attempt: UUID,
                                targetStatus: String, completion: (@Sendable (FulfillmentOverrideCommitResult) -> Void)?) {
        guard actionAttempt == attempt, isSubmittingAction else { return }
        guard Auth.auth().currentUser?.uid == key[0] else {
            commands.removeAll()
            finishAction(.denied, completion: completion)
            return
        }
        if let error {
            let outcome = FulfillmentOverrideCommitResult.from(error: error)
            switch outcome {
            case .denied, .conflict, .invalid, .blocked:
                commands.removeValue(forKey: key)
            default: break // unknown outcome keeps the exact command for retry
            }
            finishAction(outcome, completion: completion)
            errorMessage = Self.userFriendlyErrorMessage(error)
            return
        }
        guard receipt.isOk,
              receipt.fulfillmentID == key[1],
              receipt.commandId == commands[key]?.id,
              receipt.toStatus == targetStatus else {
            finishAction(.stale, completion: completion)
            return
        }
        commands[key]?.accepted = true
        confirmCommand(key: key, attempt: attempt, targetStatus: targetStatus, completion: completion)
    }

    private func confirmCommand(key: [String], attempt: UUID, targetStatus: String,
                                completion: (@Sendable (FulfillmentOverrideCommitResult) -> Void)?) {
        actionProgressMessage = Language.get("Fulfillment_Command_Syncing", alter: "تم قبول الإجراء. جارٍ تأكيد الحالة من الخادم…")
        // A server-only read is the declared confirmation boundary; a callable
        // receipt or cached listener alone must never emit success.
        PPFulfillmentService.shared().refreshFulfillmentFromServer(key[1]) { [weak self] rawRecord, error in
            Task { @MainActor in
                guard let self, self.actionAttempt == attempt, self.isSubmittingAction else { return }
                guard Auth.auth().currentUser?.uid == key[0] else {
                    self.commands.removeAll()
                    self.finishAction(.denied, completion: completion)
                    return
                }
                guard error == nil, let rawRecord else {
                    self.finishAction(.stale, completion: completion)
                    return
                }
                let snapshot = FulfillmentRecordSnapshot(record: rawRecord)
                self.confirmedRecord = snapshot
                if let index = self.records.firstIndex(where: { $0.id == snapshot.id }) {
                    self.records[index] = snapshot
                }
                guard snapshot.status == targetStatus else {
                    self.finishAction(.conflict(requiresLiveRecordReload: true), completion: completion)
                    return
                }
                self.commands.removeValue(forKey: key)
                self.finishAction(.succeeded, completion: completion)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.actionAttempt == attempt, self.isSubmittingAction else { return }
            self.finishAction(.stale, completion: completion)
        }
    }

    private func finishAction(_ result: FulfillmentOverrideCommitResult,
                              completion: (@Sendable (FulfillmentOverrideCommitResult) -> Void)?) {
        isSubmittingAction = false
        actionProgressMessage = nil
        switch result {
        case .succeeded:
            retryableQuickAction = nil
            hasQuickActionRetry = false
            actionSuccessToast = Language.get("Fulfillment_Transition_Success", alter: "تم تحديث حالة الطلب بنجاح")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .stale:
            hasQuickActionRetry = retryableQuickAction != nil
            errorMessage = Language.get("Fulfillment_Command_Unconfirmed", alter: "لم تتأكد الحالة بعد. أعد المحاولة للتحقق بأمان من الإجراء نفسه.")
        case .conflict:
            retryableQuickAction = nil
            hasQuickActionRetry = false
            errorMessage = Language.get("Fulfillment_OverrideConflict", alter: "تغيرت حالة التنفيذ. راجع الحالة المباشرة قبل المتابعة.")
        case .denied:
            retryableQuickAction = nil
            hasQuickActionRetry = false
            errorMessage = Language.get("Fulfillment_OverridePermissionDenied", alter: "ليس لديك صلاحية لتنفيذ هذا الإجراء.")
        case .blocked(let message):
            retryableQuickAction = nil
            hasQuickActionRetry = false
            errorMessage = message
        case .invalid, .failed:
            hasQuickActionRetry = retryableQuickAction != nil
            errorMessage = Language.get("Fulfillment_OverrideFailed", alter: "تعذر إكمال الإجراء. تحقق من الحالة ثم أعد المحاولة.")
        }
        completion?(result)
    }

}

// MARK: - Main Fulfillment Screen

struct AdminFulfillmentListView: View {
    let session: AdminSession
    var onDismiss: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = FulfillmentListViewModel()

    // Presentation sheets
    @State private var selectedRecordForDossier: FulfillmentRecordSnapshot?
    @State private var recordForDossierPush: FulfillmentRecordSnapshot?
    @State private var recordForOverride: FulfillmentRecordSnapshot?
    @State private var recordForOverridePush: FulfillmentRecordSnapshot?
    @State private var showingFiltersSheet: Bool = false
    @State private var activeSearch: Bool = false
    @State private var parentPaymentOrderIDToOpen: String?
    @State private var showingParentOrders = false

    init(session: AdminSession, onDismiss: (() -> Void)? = nil) {
        self.session = session
        self.onDismiss = onDismiss
    }

    var body: some View {
        ZStack {
            FulfillmentTokens.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                sovereignHeaderView

                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 16) {
                        executiveHolographicCockpit
                        omniSearchBarAndQuickScope
                        spatialStagePipelineRail
                        recoverySection
                        recordsFeedSection
                    }
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.top, 12)
                    .padding(.bottom, 48)
                }
                .refreshable {
                    await viewModel.refresh()
                }
            }

            // Success feedback toast overlay
            if let toast = viewModel.actionSuccessToast {
                VStack {
                    Spacer()
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(FulfillmentTokens.emerald)
                        Text(toast)
                            .font(AdminType.subheadlineBold)
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(Color.black.opacity(0.85), in: Capsule())
                    .shadow(color: Color.black.opacity(0.15), radius: 10, y: 4)
                    .padding(.bottom, 36)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        withAnimation { viewModel.actionSuccessToast = nil }
                    }
                }
            }
        }
        .ignoresSafeArea()
        .background(overridePushLink)
        .background(dossierPushLink)
        .background(parentOrdersPushLink)
        .background(parentPaymentOrderPushLink)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .sheet(item: $selectedRecordForDossier) { record in
            FulfillmentDossierSheet(
                record: record,
                onOverride: { r in
                    selectedRecordForDossier = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        recordForOverridePush = r
                    }
                },
                onOpenParentOrder: { orderID in
                    selectedRecordForDossier = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        parentPaymentOrderIDToOpen = orderID
                    }
                },
                actionModel: viewModel
            )
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .sheet(item: $recordForOverride) { record in
            FulfillmentOverrideView(
                record: record,
                isPushMode: false,
                onDismiss: {
                    recordForOverride = nil
                },
                onCommit: { expectedStatus, target, reason, note, notify, completion in
                    viewModel.executeAdminOverride(
                        record: record,
                        expectedStatus: expectedStatus,
                        targetStatus: target,
                        reason: reason,
                        note: note,
                        notify: notify,
                        completion: completion
                    )
                }
            )
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .sheet(isPresented: $showingFiltersSheet) {
            FulfillmentFilterSheet(
                selectedMode: $viewModel.selectedMode,
                onlyUrgent: $viewModel.onlySLAUrgent,
                sortOption: $viewModel.sortOption
            )
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .onAppear { viewModel.startListening() }
        .onDisappear { viewModel.stopListening() }
    }

    private var overridePushLink: some View {
        NavigationLink(
            destination: overridePushDestination,
            isActive: Binding(
                get: { recordForOverridePush != nil },
                set: { if !$0 { recordForOverridePush = nil } }
            )
        ) {
            EmptyView()
        }
        .hidden()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var overridePushDestination: some View {
        if let record = recordForOverridePush {
            FulfillmentOverrideView(
                record: record,
                isPushMode: true,
                onDismiss: {
                    recordForOverridePush = nil
                },
                onCommit: { expectedStatus, target, reason, note, notify, completion in
                    viewModel.executeAdminOverride(
                        record: record,
                        expectedStatus: expectedStatus,
                        targetStatus: target,
                        reason: reason,
                        note: note,
                        notify: notify
                    ) { result in
                        Task { @MainActor in
                            if case .succeeded = result {
                                recordForOverridePush = nil
                            }
                            completion(result)
                        }
                    }
                }
            )
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
    }

    private var dossierPushLink: some View {
        NavigationLink(
            destination: dossierPushDestination,
            isActive: Binding(
                get: { recordForDossierPush != nil },
                set: { if !$0 { recordForDossierPush = nil } }
            )
        ) {
            EmptyView()
        }
        .hidden()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var dossierPushDestination: some View {
        if let record = recordForDossierPush {
            FulfillmentDossierView(
                record: record,
                isPushMode: true,
                onDismiss: {
                    recordForDossierPush = nil
                },
                onOverride: { r in
                    recordForOverridePush = r
                },
                onOpenParentOrder: { orderID in
                    parentPaymentOrderIDToOpen = orderID
                },
                actionModel: viewModel
            )
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
    }

    private var parentOrdersPushLink: some View {
        NavigationLink(
            destination: parentOrdersDestination,
            isActive: $showingParentOrders
        ) {
            EmptyView()
        }
        .hidden()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var parentOrdersDestination: some View {
        AdminPaymentListView(session: session) {
            showingParentOrders = false
            viewModel.reload()
        }
        .navigationBarHidden(true)
        .navigationBarBackButtonHidden(true)
        .navigationTitle("")
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    private var parentPaymentOrderPushLink: some View {
        NavigationLink(
            destination: parentPaymentOrderDestination,
            isActive: Binding(
                get: { parentPaymentOrderIDToOpen != nil },
                set: { if !$0 { parentPaymentOrderIDToOpen = nil } }
            )
        ) {
            EmptyView()
        }
        .hidden()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var parentPaymentOrderDestination: some View {
        if let orderID = parentPaymentOrderIDToOpen {
            AdminPaymentDetailView(orderID: orderID, session: session) {
                parentPaymentOrderIDToOpen = nil
                viewModel.reload()
            }
            .navigationBarHidden(true)
            .navigationBarBackButtonHidden(true)
            .navigationTitle("")
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        } else {
            EmptyView()
        }
    }

    // MARK: - 1. Sovereign Navigation Header

    private var sovereignHeaderView: some View {
        VStack(spacing: 0) {
            AdminSovereignNavigationBar(
                title: Language.get("Fulfillment_Title", alter: "طلبات التنفيذ"),
                subtitle: viewModel.queueStatusTitle,
                statusDotColor: viewModel.queueReadFailed ? FulfillmentTokens.crimson :
                    (viewModel.isFromCache || viewModel.isPartialRead || viewModel.isLoading
                        ? FulfillmentTokens.amber : FulfillmentTokens.emerald),
                onBack: {
                    if let onDismiss {
                        onDismiss()
                    } else {
                        dismiss()
                    }
                }
            ) {
                HStack(spacing: 8) {
                    // Filter Sheet Trigger
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showingFiltersSheet = true
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(FulfillmentTokens.inkPrimary)
                                .frame(width: 42, height: 42)
                                .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(FulfillmentTokens.hairline, lineWidth: 0.8)
                                )

                            if viewModel.onlySLAUrgent || viewModel.selectedMode != "all" || viewModel.sortOption != .newest {
                                Circle()
                                    .fill(FulfillmentTokens.amber)
                                    .frame(width: 8, height: 8)
                                    .offset(x: 2, y: -2)
                            }
                        }
                    }
                    .buttonStyle(.plain)

                    // Refresh Button
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        viewModel.reload()
                    } label: {
                        if viewModel.isLoading {
                            ProgressView()
                                .tint(FulfillmentTokens.primary)
                                .frame(width: 42, height: 42)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(FulfillmentTokens.inkPrimary)
                                .frame(width: 42, height: 42)
                                .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(FulfillmentTokens.hairline, lineWidth: 0.8)
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            if let progress = viewModel.actionProgressMessage {
                Label(progress, systemImage: "arrow.triangle.2.circlepath")
                    .font(AdminType.caption1)
                    .foregroundStyle(FulfillmentTokens.inkSecondary)
            }
            if let error = viewModel.queueErrorMessage {
                AdminErrorBanner(message: error, retry: { viewModel.reload() })
            }
            if let error = viewModel.errorMessage {
                AdminErrorBanner(message: error, retry: {
                    if viewModel.hasQuickActionRetry { viewModel.retryLastQuickAction() }
                    else { viewModel.reload() }
                })
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.top, 6)
            }
        }
    }

    // MARK: - 2. Executive Holographic Cockpit (Telemetry HUD)

    private var executiveHolographicCockpit: some View {
        let m = viewModel.metrics
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            // 1. Action Required / Urgent
            CockpitMetricCard(
                title: Language.get("Fulfillment_Action_Required", alter: "حرجة وتنتظر إجراء"),
                value: "\(m.actionRequiredCount)",
                badge: m.slaUrgentCount > 0 ? "\(m.slaUrgentCount) SLA" : nil,
                symbol: "flame.fill",
                accentColor: FulfillmentTokens.amber,
                isSelected: viewModel.selectedStage == .newRequests
            ) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    viewModel.selectedStage = (viewModel.selectedStage == .newRequests) ? .all : .newRequests
                }
            }

            // 2. In Preparation
            CockpitMetricCard(
                title: Language.get("Fulfillment_In_Preparation", alter: "قيد التجهيز بالمتجر"),
                value: "\(m.inPreparationCount)",
                badge: nil,
                symbol: "gearshape.2.fill",
                accentColor: FulfillmentTokens.blue,
                isSelected: viewModel.selectedStage == .preparing
            ) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    viewModel.selectedStage = (viewModel.selectedStage == .preparing) ? .all : .preparing
                }
            }

            // 3. In Transit Fleet
            CockpitMetricCard(
                title: Language.get("Fulfillment_In_Transit_Fleet", alter: "في أسطول التوصيل"),
                value: "\(m.inTransitCount)",
                badge: nil,
                symbol: "box.truck.badge.clock.fill",
                accentColor: Color.purple,
                isSelected: viewModel.selectedStage == .inTransit
            ) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    viewModel.selectedStage = (viewModel.selectedStage == .inTransit) ? .all : .inTransit
                }
            }

            // Completed child net in this bounded queue; not settlement accounting.
            CockpitMetricCard(
                title: Language.get("Fulfillment_Completed_InQueue", alter: "مكتملة في القائمة"),
                value: "\(m.completedCount)",
                badge: String(format: Language.get("Fulfillment_Completed_NetBadge", alter: "الصافي %.2f ر.ق"), m.completedProviderNet),
                symbol: "checkmark.seal.fill",
                accentColor: FulfillmentTokens.emerald,
                isSelected: viewModel.selectedStage == .completed
            ) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    viewModel.selectedStage = (viewModel.selectedStage == .completed) ? .all : .completed
                }
            }
        }
    }

    // MARK: - 3. Omni-Search & Scope Bar

    private var omniSearchBarAndQuickScope: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(FulfillmentTokens.inkSecondary)

                TextField(Language.get("Fulfillment_SearchPlaceholder", alter: "ابحث بالطلب، العميل، المتجر، أو المنتجات..."), text: $viewModel.searchText)
                    .font(AdminType.subheadline)
                    .foregroundStyle(FulfillmentTokens.inkPrimary)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)

                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(FulfillmentTokens.inkTertiary)
                    }
                    .buttonStyle(.plain)
                }

                AdminBarcodeScanButton { scanned in
                    viewModel.searchText = scanned
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerMedium, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: FulfillmentTokens.cornerMedium, style: .continuous)
                    .stroke(viewModel.searchText.isEmpty ? FulfillmentTokens.hairline : FulfillmentTokens.primary.opacity(0.6), lineWidth: 1)
            )

            // Quick Filters Bar
            if viewModel.metrics.slaUrgentCount > 0 || viewModel.selectedMode != "all" {
                HStack(spacing: 8) {
                    if viewModel.metrics.slaUrgentCount > 0 {
                        Button {
                            withAnimation { viewModel.onlySLAUrgent.toggle() }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                Text(Language.get("Fulfillment_SLA_Urgent", alter: "متأخر عن SLA"))
                                Text("\(viewModel.metrics.slaUrgentCount)")
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.white.opacity(0.2), in: Capsule())
                            }
                            .font(AdminType.caption2Bold)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(viewModel.onlySLAUrgent ? FulfillmentTokens.crimson : FulfillmentTokens.crimsonSoft, in: Capsule())
                            .foregroundStyle(viewModel.onlySLAUrgent ? .white : FulfillmentTokens.crimson)
                        }
                        .buttonStyle(.plain)
                    }

                    if viewModel.selectedMode != "all" {
                        Button {
                            viewModel.selectedMode = "all"
                        } label: {
                            HStack(spacing: 4) {
                                Text(viewModel.selectedMode == "platform" ? Language.get("Fulfillment_Mode_Platform", alter: "المنصة") : Language.get("Fulfillment_Mode_Partner", alter: "شريك"))
                                Image(systemName: "xmark")
                            }
                            .font(AdminType.caption2Bold)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(FulfillmentTokens.primarySoft, in: Capsule())
                            .foregroundStyle(FulfillmentTokens.primary)
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()
                }
            }
        }
    }

    // MARK: - 4. Spatial Stage Pipeline Rail

    private var spatialStagePipelineRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(FulfillmentStage.allCases) { stage in
                    let isSelected = viewModel.selectedStage == stage
                    let count = viewModel.count(for: stage)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                            viewModel.selectedStage = stage
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: stage.symbol)
                                .font(.system(size: 13, weight: .bold))

                            Text(stage.title)
                                .font(AdminType.subheadlineBold)

                            Text("\(count)")
                                .font(AdminType.caption2Bold)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    isSelected ? Color.white.opacity(0.25) : FulfillmentTokens.inkSecondary.opacity(0.12),
                                    in: Capsule()
                                )
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(
                            isSelected ? stage.tone.opacity(0.13) : FulfillmentTokens.surface,
                            in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerMedium, style: .continuous)
                        )
                        .foregroundStyle(isSelected ? stage.tone : FulfillmentTokens.inkSecondary)
                        .overlay(
                            RoundedRectangle(cornerRadius: FulfillmentTokens.cornerMedium, style: .continuous)
                                .stroke(isSelected ? stage.tone.opacity(0.55) : Color.clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
    }

    // Missing children are parent-order exceptions, not synthetic fulfillments.
    // Opening the existing detail retains its server-verified initialization flow.
    @ViewBuilder
    private var recoverySection: some View {
        if viewModel.isCheckingRecovery {
            HStack(spacing: 10) {
                ProgressView()
                Text(Language.get("Fulfillment_Recovery_Checking", alter: nil))
                    .font(AdminType.caption)
                    .foregroundStyle(FulfillmentTokens.inkSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if !viewModel.recoveryOrders.isEmpty || viewModel.recoveryError != nil || viewModel.recoveryCheckLimited {
            VStack(alignment: .leading, spacing: 14) {
                Label(Language.get("Fulfillment_Recovery_Title", alter: nil), systemImage: "exclamationmark.folder")
                    .font(AdminType.headline)
                    .foregroundStyle(FulfillmentTokens.inkPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(Language.get("Fulfillment_Recovery_Subtitle", alter: nil))
                    .font(AdminType.subheadline)
                    .foregroundStyle(FulfillmentTokens.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(viewModel.recoveryOrders) { order in
                    Button {
                        parentPaymentOrderIDToOpen = order.id
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(order.orderNumber)
                                .font(AdminType.subheadlineBold)
                                .environment(\.layoutDirection, .leftToRight)
                            Text(Language.get(order.reason == "missing_children"
                                ? "Fulfillment_Recovery_Missing" : "Fulfillment_Recovery_Invalid", alter: nil))
                                .font(AdminType.caption)
                            Label(Language.get("Fulfillment_Recovery_Review", alter: nil), systemImage: "chevron.forward")
                                .font(AdminType.subheadlineBold)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .foregroundStyle(FulfillmentTokens.inkPrimary)
                        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: 14))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Language.get("Fulfillment_Recovery_ReviewHint", alter: nil))
                }
                if let error = viewModel.recoveryError {
                    Text(Language.get("Fulfillment_Recovery_CheckFailed", alter: nil))
                        .font(AdminType.subheadlineBold)
                    Text(error)
                        .font(AdminType.caption)
                        .foregroundStyle(FulfillmentTokens.inkSecondary)
                    Button(Language.get("Retry", alter: nil)) { viewModel.reload() }
                        .frame(minHeight: 44)
                }
                if viewModel.recoveryCheckLimited {
                    Text(Language.get("Fulfillment_Recovery_Limited", alter: nil))
                        .font(AdminType.caption)
                        .foregroundStyle(FulfillmentTokens.inkSecondary)
                }
                Button(Language.get("Fulfillment_Recovery_AllOrders", alter: nil)) {
                    showingParentOrders = true
                }
                .font(AdminType.subheadlineBold)
                .frame(minHeight: 44)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FulfillmentTokens.amberSoft, in: RoundedRectangle(cornerRadius: 20))
            .multilineTextAlignment(.leading)
        }
    }

    // MARK: - 5. Records Feed Section

    @ViewBuilder
    private var recordsFeedSection: some View {
        if viewModel.isLoading && viewModel.records.isEmpty {
            VStack(spacing: 16) {
                ForEach(0..<4, id: \.self) { _ in
                    ShimmerCardPlaceholder()
                }
            }
        } else if viewModel.records.isEmpty && (viewModel.queueReadFailed || viewModel.isPartialRead) {
            AdminEmptyStateView(
                symbol: "exclamationmark.arrow.triangle.2.circlepath",
                title: Language.get("Fulfillment_ReadFailed", alter: nil),
                subtitle: Language.get("Fulfillment_ReadFailed_Subtitle", alter: nil)
            )
        } else if viewModel.records.isEmpty && viewModel.isFromCache {
            AdminEmptyStateView(
                symbol: "wifi.slash",
                title: Language.get("Fulfillment_CachedEmpty_Title", alter: nil),
                subtitle: Language.get("Fulfillment_CachedEmpty_Subtitle", alter: nil)
            )
        } else if viewModel.filteredRecords.isEmpty && viewModel.recoveryOrders.isEmpty &&
                    !viewModel.isCheckingRecovery && viewModel.recoveryError == nil {
            AdminEmptyStateView(
                symbol: "shippingbox.fill",
                title: Language.get("Fulfillment_No_Orders", alter: "لا توجد طلبات في هذا النطاق"),
                subtitle: Language.get("Fulfillment_No_Orders_Sub", alter: "يمكنك تغيير مرحلة المعالجة أو مسح خيارات البحث")
            )
            .padding(.top, 40)
            if viewModel.hasActiveFilters {
                Button(Language.get("Fulfillment_ClearFilters", alter: nil)) { viewModel.clearFilters() }
                    .frame(minHeight: 44)
            }
        } else if !viewModel.filteredRecords.isEmpty {
            VStack(spacing: 14) {
                // Header result indicator
                HStack {
                    Text(String(format: Language.get("Fulfillment_Showing_Format", alter: "عرض %@ من %@ طلب"), "\(viewModel.filteredRecords.count)", "\(viewModel.records.count)"))
                        .font(AdminType.captionBold)
                        .foregroundStyle(FulfillmentTokens.inkSecondary)

                    Spacer()

                    Text(viewModel.sortOption.title)
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkTertiary)
                }
                .padding(.horizontal, 4)

                ForEach(viewModel.filteredRecords) { record in
                    FulfillmentHeroCard(
                        record: record,
                        onTapCard: {
                            recordForDossierPush = record
                        },
                        onOverride: {
                            recordForOverridePush = record
                        },
                        onQuickAdvance: { target in
                            viewModel.quickAdvance(record: record, targetStatus: target)
                        },
                        actionsDisabled: viewModel.isSubmittingAction || viewModel.hasQuickActionRetry || viewModel.isFromCache
                    )
                }
            }
        }
    }
}

// MARK: - Subviews: Cockpit Metric Card

private struct CockpitMetricCard: View {
    let title: String
    let value: String
    let badge: String?
    let symbol: String
    let accentColor: Color
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(accentColor)
                        .frame(width: 32, height: 32)
                        .background(accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Spacer()

                    if let badge {
                        Text(badge)
                            .font(AdminType.caption2Bold)
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(accentColor.opacity(0.12), in: Capsule())
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(value)
                        .font(.system(size: 26, weight: .black, design: .rounded))
                        .foregroundStyle(FulfillmentTokens.inkPrimary)
                        .monospacedDigit()

                    Text(title)
                        .font(AdminType.caption2Bold)
                        .foregroundStyle(FulfillmentTokens.inkSecondary)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous)
                    .stroke(isSelected ? accentColor : FulfillmentTokens.hairline, lineWidth: isSelected ? 2 : 1)
            )
            .shadow(color: isSelected ? accentColor.opacity(0.15) : Color.black.opacity(0.02), radius: isSelected ? 8 : 4, y: 2)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Subviews: Flagship Hero Order Card

private struct FulfillmentHeroCard: View {
    let record: FulfillmentRecordSnapshot
    let onTapCard: () -> Void
    var onOverride: (() -> Void)? = nil
    let onQuickAdvance: (String) -> Void
    var actionsDisabled = false

    @State private var copied: Bool = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top Ribbon
            let headerLayout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
            headerLayout {
                // Order Number with Copy Trigger
                Button {
                    UIPasteboard.general.string = record.parentOrderNumber
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { copied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { copied = false }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(record.parentOrderNumber)
                            .font(AdminType.subheadlineBold)
                            .monospacedDigit()
                            .environment(\.layoutDirection, .leftToRight)
                            .foregroundStyle(FulfillmentTokens.inkPrimary)

                        Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(copied ? FulfillmentTokens.emerald : FulfillmentTokens.inkTertiary)
                    }
                }
                .buttonStyle(.plain)

                if record.isSLAUrgent {
                    HStack(spacing: 3) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(Language.get("Fulfillment_SLA_Urgent", alter: "SLA متأخر"))
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(FulfillmentTokens.crimson, in: Capsule())
                }

                Spacer()

                // Status Badge with Ambient Halo
                HStack(spacing: 5) {
                    Circle()
                        .fill(record.statusTone)
                        .frame(width: 6, height: 6)

                    Text(record.displayStatus)
                        .font(AdminType.caption2Bold)
                        .foregroundStyle(record.statusTone)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(record.statusTone.opacity(0.12), in: Capsule())
                .overlay(Capsule().stroke(record.statusTone.opacity(0.25), lineWidth: 0.8))
            }


            // Middle Section: Customer & Provider Intelligence
            VStack(alignment: .leading, spacing: 8) {
                let identityLayout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
                identityLayout {
                    // Customer Profile Pill
                    HStack(spacing: 8) {
                        Image(systemName: "person.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(FulfillmentTokens.primary)
                            .frame(width: 26, height: 26)
                            .background(FulfillmentTokens.primarySoft, in: RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 1) {
                            Text(record.customerName)
                                .font(AdminType.subheadlineBold)
                                .foregroundStyle(FulfillmentTokens.inkPrimary)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)

                            Text(record.elapsedFormatted)
                                .font(AdminType.caption2)
                                .foregroundStyle(FulfillmentTokens.inkTertiary)
                        }
                    }

                    Spacer()

                    // Store / Fulfillment Mode Pill
                    HStack(spacing: 6) {
                        Image(systemName: record.isPlatformOwned ? "building.2.crop.circle.fill" : "storefront.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(record.isPlatformOwned ? FulfillmentTokens.indigo : FulfillmentTokens.amber)

                        Text(record.storeName)
                            .font(AdminType.caption2Bold)
                            .foregroundStyle(FulfillmentTokens.inkSecondary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(FulfillmentTokens.surfaceSecondary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                // Item Preview Visual Strip
                if !record.items.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(record.items.prefix(4)) { item in
                                HStack(spacing: 6) {
                                    if let url = item.imageURL {
                                        AdminRemoteImage(url: url, contentMode: .fill, targetSize: CGSize(width: 28, height: 28)) {
                                            Image(systemName: "shippingbox")
                                                .font(.system(size: 11))
                                                .foregroundStyle(FulfillmentTokens.inkTertiary)
                                        }
                                        .frame(width: 28, height: 28)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    } else {
                                        Image(systemName: "shippingbox.fill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(FulfillmentTokens.inkTertiary)
                                            .frame(width: 28, height: 28)
                                            .background(FulfillmentTokens.surfaceSecondary, in: RoundedRectangle(cornerRadius: 6))
                                    }

                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title)
                                            .font(AdminType.caption2Bold)
                                            .foregroundStyle(FulfillmentTokens.inkPrimary)
                                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)

                                        Text("×\(item.quantity)")
                                            .font(AdminType.caption2)
                                            .foregroundStyle(FulfillmentTokens.inkTertiary)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(FulfillmentTokens.surfaceSecondary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                            }

                            if record.items.count > 4 {
                                Text("+\(record.items.count - 4)")
                                    .font(AdminType.caption2Bold)
                                    .foregroundStyle(FulfillmentTokens.inkSecondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .background(FulfillmentTokens.surfaceSecondary, in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
            }
            Divider()

            // Bottom Action Bar & Financial Summary
            let actionLayout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 6))
            actionLayout {
                // Price & Items Count
                VStack(alignment: .leading, spacing: 1) {
                    Text(String(format: "%.2f %@", record.providerNet, record.currency == "QAR" ? Language.get("Currency_QAR", alter: "ر.ق") : record.currency))
                        .font(AdminType.title3Bold)
                        .foregroundStyle(FulfillmentTokens.inkPrimary)
                        .monospacedDigit()

                    Text("\(record.items.count) \(Language.get("Fulfillment_Items", alter: "عناصر"))")
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkTertiary)
                }

                Spacer()

                // Context Quick Action
                if let action = record.nextQuickAction {
                    Button {
                        onQuickAdvance(action.targetStatus)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: action.symbol)
                                .font(.system(size: 12, weight: .bold))
                            Text(action.title)
                                .font(AdminType.captionBold)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(FulfillmentTokens.primary, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)

                    }
                    .buttonStyle(.plain)
                    .disabled(actionsDisabled)
                }

                // Privileged Admin Override Push Trigger
                if let onOverride {
                    Button(action: onOverride) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(FulfillmentTokens.crimson)
                            .frame(width: 44, height: 44)
                            .background(FulfillmentTokens.crimsonSoft, in: RoundedRectangle(cornerRadius: 12))
                            
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Language.get("Fulfillment_Admin_Override_Title", alter: "تعديل إداري"))
                }

                // Details Chevron Button
                Button(action: onTapCard) {
                    Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(FulfillmentTokens.inkSecondary)
                        .frame(width: 44, height: 44)
                        .background(FulfillmentTokens.surfaceSecondary, in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Language.get("Details", alter: "Details"))
            }
        }
        .padding(14)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(record.isSLAUrgent ? FulfillmentTokens.crimson.opacity(0.7) : Color.clear, lineWidth: 1.5)
        )

        .contentShape(Rectangle())
        .onTapGesture(perform: onTapCard)
    }
}

// MARK: - Subviews: Fulfillment Order Dossier & Command Suite

private typealias FulfillmentDossierSheet = FulfillmentDossierView

struct FulfillmentDossierView: View {
    let record: FulfillmentRecordSnapshot
    var isPushMode: Bool = true
    var onDismiss: (() -> Void)? = nil
    let onOverride: (FulfillmentRecordSnapshot) -> Void
    let onOpenParentOrder: (String) -> Void
    @ObservedObject var actionModel: FulfillmentListViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var events: [FulfillmentEventSnapshot] = []
    @State private var isLoadingEvents: Bool = true
    @State private var eventsListener: (any ListenerRegistration)?
    @State private var eventsListenerGeneration = UUID()
    @State private var recordForOverridePush: FulfillmentRecordSnapshot?
    @State private var pushedParentOrderID: String?
    @State private var liveRecord: FulfillmentRecordSnapshot?
    @State private var recordListener: (any ListenerRegistration)?
    @State private var recordListenerGeneration = UUID()
    @State private var isRecordLive = false
    @State private var recordReadError: String?
    @State private var eventsError: String?
    @State private var eventsFromCache = true

    private var currentRecord: FulfillmentRecordSnapshot { liveRecord ?? record }
    private var canAct: Bool {
        isRecordLive && recordReadError == nil && !actionModel.isSubmittingAction &&
            !actionModel.hasQuickActionRetry && PPFulfillmentService.shared().canAdminOverride()
    }

    private var statusBarHeight: CGFloat {
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }) {
            return max(window.safeAreaInsets.top, 44)
        }
        return 47
    }

    var body: some View {
        if isPushMode {
            dossierContent
                .navigationBarHidden(true)
        } else {
            NavigationView {
                dossierContent
                    .navigationBarHidden(true)
            }
        }
    }

    private var dossierContent: some View {
        ZStack {
            FulfillmentTokens.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                if isPushMode {
                    sovereignPushHeader
                } else {
                    sovereignSheetHeader
                }

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 20) {
                        if let error = recordReadError {
                            AdminErrorBanner(message: error, retry: restartRecordListener)
                        } else {
                            if !isRecordLive {
                                Text(Language.get("Fulfillment_Connection_Cached", alter: "بيانات محفوظة"))
                                    .font(AdminType.caption1)
                                    .foregroundStyle(FulfillmentTokens.inkSecondary)
                            }
                            dossierJourneyStepper
                            financialSettlementMatrix
                            customerBlueprintCard
                            productManifestCard
                            deliveryCourierCard
                            auditTimelineCard
                        }
                    }
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.top, 14)
                    .padding(.bottom, 120)
                }
            }

            // Sticky Action Dock at bottom
            VStack {
                Spacer()
                stickyCommandDock
            }
        }
        .background(overridePushLink)
        .background(parentPaymentOrderPushLink)
        .onAppear {
            startRecordListener()
            startListeningEvents()
        }
        .onDisappear {
            stopRecordListener()
            stopListeningEvents()
        }
        .onReceive(actionModel.$confirmedRecord) { snapshot in
            guard let snapshot, snapshot.id == record.id else { return }
            liveRecord = snapshot
            isRecordLive = true
        }
        .interactiveDismissDisabled(actionModel.isSubmittingAction)
    }

    private var sovereignPushHeader: some View {
        AdminSovereignNavigationBar(
            title: currentRecord.parentOrderNumber,
            subtitle: currentRecord.displayStatus,
            statusDotColor: currentRecord.statusTone,
            customTopSpacing: 0,
            onBack: {
                if let onDismiss {
                    onDismiss()
                } else {
                    dismiss()
                }
            }
        ) {
            Button {
                recordForOverridePush = currentRecord
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "slider.horizontal.3")
                    Text(Language.get("Fulfillment_Admin_Override_Title", alter: "تعديل إداري"))
                }
                .font(AdminType.captionBold)
                .foregroundStyle(FulfillmentTokens.crimson)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(FulfillmentTokens.crimsonSoft, in: Capsule())
                .overlay(Capsule().stroke(FulfillmentTokens.crimson.opacity(0.3), lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .disabled(!canAct)
        }
    }

    private var sovereignSheetHeader: some View {
        HStack(alignment: .center) {
            Button(Language.get("Close", alter: "إغلاق")) {
                if let onDismiss {
                    onDismiss()
                } else {
                    dismiss()
                }
            }
            .font(AdminType.subheadlineBold)
            .foregroundStyle(FulfillmentTokens.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(FulfillmentTokens.primarySoft, in: Capsule())

            Spacer()

            VStack(spacing: 2) {
                Text(currentRecord.parentOrderNumber)
                    .font(AdminType.headline)
                    .foregroundStyle(FulfillmentTokens.inkPrimary)
                Text(currentRecord.displayStatus)
                    .font(AdminType.caption2)
                    .foregroundStyle(currentRecord.statusTone)
            }

            Spacer()

            Button {
                recordForOverridePush = currentRecord
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "slider.horizontal.3")
                    Text(Language.get("Fulfillment_Admin_Override_Title", alter: "تعديل إداري"))
                }
                .font(AdminType.captionBold)
                .foregroundStyle(FulfillmentTokens.crimson)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(FulfillmentTokens.crimsonSoft, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canAct)
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, 14)
        .background(AdminSurface.surface)
        .overlay(Divider().background(FulfillmentTokens.hairline), alignment: .bottom)
    }

    private var overridePushLink: some View {
        NavigationLink(
            destination: overridePushDestination,
            isActive: Binding(
                get: { recordForOverridePush != nil },
                set: { if !$0 { recordForOverridePush = nil } }
            )
        ) {
            EmptyView()
        }
        .hidden()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var overridePushDestination: some View {
        if let rec = recordForOverridePush {
            FulfillmentOverrideView(
                record: rec,
                isPushMode: true,
                onDismiss: {
                    recordForOverridePush = nil
                },
                onCommit: { expectedStatus, target, reason, note, notify, completion in
                    actionModel.executeAdminOverride(
                        record: rec, expectedStatus: expectedStatus, targetStatus: target,
                        reason: reason, note: note, notify: notify, completion: completion
                    )
                }
            )
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
    }

    private var parentPaymentOrderPushLink: some View {
        NavigationLink(
            destination: parentPaymentOrderDestination,
            isActive: Binding(
                get: { pushedParentOrderID != nil },
                set: { if !$0 { pushedParentOrderID = nil } }
            )
        ) {
            EmptyView()
        }
        .hidden()
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var parentPaymentOrderDestination: some View {
        if let orderID = pushedParentOrderID {
            AdminPaymentDetailView(orderID: orderID, session: AdminSession(source: PPAdminSessionSnapshot())) {
                pushedParentOrderID = nil
            }
            .navigationBarHidden(true)
            .navigationBarBackButtonHidden(true)
            .navigationTitle("")
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        } else {
            EmptyView()
        }
    }

    // 1. Spatial Stage Journey Stepper
    private var dossierJourneyStepper: some View {
        let stages: [(title: String, symbol: String, isDone: Bool, isCurrent: Bool)] = [
            (Language.get("Fulfillment_Status_NewRequest", alter: "جديد"), "bell.fill", currentRecord.stage != .newRequests, currentRecord.stage == .newRequests),
            (Language.get("Fulfillment_Status_Accepted", alter: "مقبول"), "hand.thumbsup.fill", currentRecord.stage != .newRequests && currentRecord.stage != .preparing, currentRecord.stage == .preparing),
            (Language.get("Fulfillment_Status_Preparing", alter: "تجهيز"), "gearshape.2.fill", currentRecord.stage == .ready || currentRecord.stage == .inTransit || currentRecord.stage == .delivered || currentRecord.stage == .completed, currentRecord.stage == .ready),
            (Language.get("Fulfillment_Status_InTransit", alter: "توصيل"), "box.truck.fill", currentRecord.stage == .delivered || currentRecord.stage == .completed, currentRecord.stage == .inTransit),
            (Language.get("Fulfillment_Status_Completed", alter: "مكتمل"), "checkmark.seal.fill", currentRecord.stage == .completed, currentRecord.stage == .completed)
        ]

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(Language.get("Fulfillment_Workflow_Title", alter: "مسار حركة الطلب"))
                    .font(AdminType.captionBold)
                    .foregroundStyle(FulfillmentTokens.inkSecondary)

                Spacer()

                HStack(spacing: 5) {
                    Image(systemName: currentRecord.statusSymbol)
                    Text(currentRecord.displayStatus)
                }
                .font(AdminType.caption2Bold)
                .foregroundStyle(currentRecord.statusTone)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(currentRecord.statusTone.opacity(0.12), in: Capsule())
            }

            HStack(spacing: 0) {
                ForEach(0..<stages.count, id: \.self) { i in
                    let item = stages[i]
                    VStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(item.isCurrent ? currentRecord.statusTone : (item.isDone ? FulfillmentTokens.emerald : FulfillmentTokens.surfaceSecondary))
                                .frame(width: 32, height: 32)

                            Image(systemName: item.isDone ? "checkmark" : item.symbol)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(item.isCurrent || item.isDone ? .white : FulfillmentTokens.inkTertiary)
                        }
                        .overlay(
                            item.isCurrent ? Circle().stroke(currentRecord.statusTone.opacity(0.3), lineWidth: 5) : nil
                        )

                        Text(item.title)
                            .font(AdminType.caption2Bold)
                            .foregroundStyle(item.isCurrent ? FulfillmentTokens.inkPrimary : FulfillmentTokens.inkSecondary)
                    }

                    if i < stages.count - 1 {
                        Rectangle()
                            .fill(item.isDone ? FulfillmentTokens.emerald : FulfillmentTokens.hairline)
                            .frame(height: 2)
                            .padding(.bottom, 22)
                    }
                }
            }
        }
        .padding(18)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous).stroke(FulfillmentTokens.hairline))
    }

    // 2. Financial Ledger Matrix
    private var financialSettlementMatrix: some View {
        VStack(spacing: 12) {
            HStack {
                Label(Language.get("Fulfillment_DetailSettlement", alter: "التسوية المالية"), systemImage: "banknote.fill")
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(FulfillmentTokens.inkPrimary)
                Spacer()
                Text(currentRecord.currency)
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(FulfillmentTokens.inkTertiary)
            }

            Divider().background(FulfillmentTokens.hairline)

            HStack {
                DossierLedgerRow(title: Language.get("Fulfillment_Ledger_Subtotal", alter: "الإجمالي الفرعي"), value: String(format: "%.2f", currentRecord.subtotal))
                Spacer()
                DossierLedgerRow(title: Language.get("Fulfillment_Ledger_Commission", alter: "عمولة المنصة"), value: String(format: "%.2f", currentRecord.platformCommission))
            }

            HStack {
                DossierLedgerRow(title: Language.get("Fulfillment_Ledger_RecordedOrderDeliveryFee", alter: "رسوم توصيل الطلب بالكامل"), value: currentRecord.deliveryFee.map { String(format: "%.2f", $0) } ?? Language.get("Fulfillment_Ledger_UnknownFee", alter: "غير محددة"))
                Spacer()
                DossierLedgerRow(title: Language.get("Fulfillment_Ledger_ProviderNet", alter: "صافي المتجر"), value: String(format: "%.2f", currentRecord.providerNet), isBold: true)
            }
        }
        .padding(16)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous).stroke(FulfillmentTokens.hairline))
    }

    // 3. Customer Blueprint Card
    private var customerBlueprintCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(Language.get("Fulfillment_DetailCustomer", alter: "بيانات العميل"), systemImage: "person.fill")
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(FulfillmentTokens.inkPrimary)
                Spacer()
                Text(currentRecord.customerID.prefix(8).uppercased())
                    .font(AdminType.caption2)
                    .foregroundStyle(FulfillmentTokens.inkTertiary)
            }

            Divider().background(FulfillmentTokens.hairline)

            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(FulfillmentTokens.primary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(currentRecord.customerName)
                        .font(AdminType.headline)
                        .foregroundStyle(FulfillmentTokens.inkPrimary)

                    if let phone = currentRecord.customerPhone, !phone.isEmpty {
                        Text(phone)
                            .font(AdminType.caption1)
                            .foregroundStyle(FulfillmentTokens.inkSecondary)
                    }
                }

                Spacer()

                if let phone = currentRecord.customerPhone, let url = URL(string: "tel://\(phone)"), !phone.isEmpty {
                    Button {
                        UIApplication.shared.open(url)
                    } label: {
                        Image(systemName: "phone.circle.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(FulfillmentTokens.emerald)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous).stroke(FulfillmentTokens.hairline))
    }

    // 4. Product Manifest Card
    private var productManifestCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(Language.get("Fulfillment_DetailItems", alter: "محتويات وعناصر الطلب"), systemImage: "list.bullet.rectangle.portrait.fill")
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(FulfillmentTokens.inkPrimary)
                Spacer()
                Text("\(currentRecord.items.count) \(Language.get("Fulfillment_Items", alter: "عناصر"))")
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(FulfillmentTokens.inkTertiary)
            }

            Divider().background(FulfillmentTokens.hairline)

            VStack(spacing: 10) {
                ForEach(currentRecord.items) { item in
                    HStack(spacing: 12) {
                        if let url = item.imageURL {
                            AdminRemoteImage(url: url, contentMode: .fill, targetSize: CGSize(width: 44, height: 44)) {
                                Image(systemName: "shippingbox")
                                    .font(.system(size: 16))
                                    .foregroundStyle(FulfillmentTokens.inkTertiary)
                            }
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        } else {
                            Image(systemName: "shippingbox.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(FulfillmentTokens.inkTertiary)
                                .frame(width: 44, height: 44)
                                .background(FulfillmentTokens.surfaceSecondary, in: RoundedRectangle(cornerRadius: 10))
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(AdminType.subheadlineBold)
                                .foregroundStyle(FulfillmentTokens.inkPrimary)
                                .lineLimit(2)

                            if let opts = item.variantOptions {
                                Text(opts)
                                    .font(AdminType.caption2)
                                    .foregroundStyle(FulfillmentTokens.inkTertiary)
                            }
                        }

                        Spacer()

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(String(format: "%.2f %@", item.totalPrice, Language.get("Currency_QAR", alter: "ر.ق")))
                                .font(AdminType.subheadlineBold)
                                .foregroundStyle(FulfillmentTokens.inkPrimary)
                                .monospacedDigit()

                            Text("×\(item.quantity)")
                                .font(AdminType.caption2Bold)
                                .foregroundStyle(FulfillmentTokens.inkSecondary)
                        }
                    }
                    .padding(8)
                    .background(FulfillmentTokens.surfaceSecondary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .padding(16)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous).stroke(FulfillmentTokens.hairline))
    }

    // 5. Delivery & Logistics Card
    private var deliveryCourierCard: some View {
        let isDeliveryActive = currentRecord.status == "delivery_requested" ||
                              currentRecord.status == "delivery_assigned" ||
                              currentRecord.status == "awaiting_handover" ||
                              currentRecord.status == "handed_over" ||
                              currentRecord.status == "in_transit" ||
                              currentRecord.status == "delivered"

        let deliveryModeDisplay = currentRecord.deliveryCompanyID.isEmpty
            ? Language.get("Fulfillment_Delivery_Unspecified", alter: "لم تحدد جهة التوصيل")
            : Language.get("Fulfillment_Delivery_Mode_Company", alter: "أسطول التوصيل")

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(Language.get("Fulfillment_Section_Logistics", alter: "بيانات التنفيذ والشحن"), systemImage: "box.truck.fill")
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(FulfillmentTokens.inkPrimary)
                Spacer()

                if isDeliveryActive {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(currentRecord.statusTone)
                            .frame(width: 6, height: 6)
                        Text(currentRecord.displayStatus)
                    }
                    .font(AdminType.caption2Bold)
                    .foregroundStyle(currentRecord.statusTone)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(currentRecord.statusTone.opacity(0.12), in: Capsule())
                } else {
                    Text(deliveryModeDisplay)
                        .font(AdminType.caption2Bold)
                        .foregroundStyle(FulfillmentTokens.indigo)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(FulfillmentTokens.indigoSoft, in: Capsule())
                }
            }

            Divider().background(FulfillmentTokens.hairline)

            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Language.get("Fulfillment_DetailOwner", alter: "التنفيذ بواسطة"))
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkTertiary)
                    Text(currentRecord.storeName)
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(FulfillmentTokens.inkPrimary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text(Language.get("Fulfillment_DetailMode", alter: "نوع التنفيذ"))
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkTertiary)
                    Text(currentRecord.isPlatformOwned ? Language.get("Fulfillment_Mode_Platform", alter: "تنفيذ المنصة") : Language.get("Fulfillment_Mode_Partner", alter: "متجر شريك"))
                        .font(AdminType.captionBold)
                        .foregroundStyle(FulfillmentTokens.primary)
                }
            }

            if !currentRecord.driverID.isEmpty {
                Divider().background(FulfillmentTokens.hairline)
                VStack(alignment: .leading, spacing: 4) {
                    Label(Language.get("Fulfillment_Delivery_Driver", alter: "مندوب التوصيل"), systemImage: "person.fill")
                        .font(AdminType.caption2)
                    Text(currentRecord.driverName ?? currentRecord.driverID)
                        .font(AdminType.subheadlineBold)
                    if let phone = currentRecord.driverPhone {
                        Text(phone).font(AdminType.caption1).environment(\.layoutDirection, .leftToRight)
                    }
                }
                .foregroundStyle(FulfillmentTokens.inkSecondary)
            }
            if isDeliveryActive {
                Divider().background(FulfillmentTokens.hairline)

                HStack {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(currentRecord.statusTone)

                    Text(currentRecord.displayStatus)
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkSecondary)

                    Spacer()

                    Text(deliveryModeDisplay)
                        .font(AdminType.caption2Bold)
                        .foregroundStyle(FulfillmentTokens.inkTertiary)
                }
            }
        }
        .padding(16)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous).stroke(FulfillmentTokens.hairline))
    }

    // 6. Real-time Audit Timeline Stream
    private var auditTimelineCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(Language.get("Fulfillment_DetailTimeline", alter: "سجل حركات وتدقيق الطلب"), systemImage: "clock.arrow.circlepath")
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(FulfillmentTokens.inkPrimary)

                Spacer()

                if isLoadingEvents {
                    ProgressView().scaleEffect(0.8)
                }
            }

            Divider().background(FulfillmentTokens.hairline)

            if let error = eventsError {
                AdminErrorBanner(message: error, retry: restartEventsListener)
            }
            if eventsFromCache || (eventsError != nil && !events.isEmpty) {
                Text(Language.get("Fulfillment_Timeline_Stale", alter: "سجل محفوظ؛ لم يتأكد أحدث سجل من الخادم."))
                    .font(AdminType.caption2)
                    .foregroundStyle(FulfillmentTokens.inkSecondary)
            }
            if events.isEmpty && !isLoadingEvents && eventsError == nil && !eventsFromCache {
                Text(Language.get("Fulfillment_NoEvents", alter: "لم تسجل أي حركات إضافية بعد"))
                    .font(AdminType.caption1)
                    .foregroundStyle(FulfillmentTokens.inkTertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(events) { ev in
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(FulfillmentTokens.primary)
                                .frame(width: 8, height: 8)
                                .padding(.top, 5)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(ev.displayAction)
                                        .font(AdminType.captionBold)
                                        .foregroundStyle(FulfillmentTokens.inkPrimary)

                                    Spacer()

                                    if let date = ev.timestamp {
                                        Text(date.formatted(date: .abbreviated, time: .shortened))
                                            .font(AdminType.caption2)
                                            .foregroundStyle(FulfillmentTokens.inkTertiary)
                                    }
                                }

                                if let actor = ev.actorUID, !actor.isEmpty {
                                    let roleTitle = ev.displayActorRole ?? ev.actorRole
                                    Text([roleTitle, actor].compactMap { $0 }.joined(separator: " · "))
                                        .font(AdminType.caption2)
                                        .foregroundStyle(FulfillmentTokens.inkTertiary)
                                        .environment(\.layoutDirection, .leftToRight)
                                        .textSelection(.enabled)
                                }
                                if let note = ev.displayNote, !note.isEmpty {
                                    Text(note)
                                        .font(AdminType.caption2)
                                        .foregroundStyle(FulfillmentTokens.inkSecondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous).stroke(FulfillmentTokens.hairline))
    }

    // 7. Sticky Command Dock — NextGen V7 Studio Reinvention
    private var stickyCommandDock: some View {
        VStack(spacing: 8) {
            // Live Status Notifications / Progress
            if let progress = actionModel.actionProgressMessage {
                HStack(spacing: 6) {
                    ProgressView()
                        .scaleEffect(0.75)
                    Text(progress)
                        .font(AdminType.caption2Bold)
                        .foregroundStyle(FulfillmentTokens.inkPrimary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(FulfillmentTokens.hairline, lineWidth: 0.75))
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }
            if let error = actionModel.errorMessage {
                AdminErrorBanner(message: error, retry: {
                    if actionModel.hasQuickActionRetry { actionModel.retryLastQuickAction() }
                    else { restartRecordListener() }
                })
                .transition(.opacity)
            }
            if let success = actionModel.actionSuccessToast {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .bold))
                    Text(success)
                        .font(AdminType.caption2Bold)
                }
                .foregroundStyle(FulfillmentTokens.emerald)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(FulfillmentTokens.emeraldSoft, in: Capsule())
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }

            // NextGen V7 Command Island
            HStack(spacing: 10) {
                if let action = currentRecord.nextQuickAction {
                    // Active Stage: Primary Action Advance Button
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        actionModel.quickAdvance(record: currentRecord, targetStatus: action.targetStatus)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: action.symbol)
                                .font(.system(size: 16, weight: .bold))
                            Text(action.title)
                                .font(AdminType.subheadlineBold)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            LinearGradient(
                                colors: [currentRecord.statusTone, currentRecord.statusTone.opacity(0.88)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.white.opacity(0.24), lineWidth: 1)
                        )
                        .shadow(color: currentRecord.statusTone.opacity(0.32), radius: 10, x: 0, y: 5)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canAct)

                    // Secondary: Open Parent Order Button
                    if !currentRecord.parentOrderID.isEmpty {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            pushedParentOrderID = currentRecord.parentOrderID
                            onOpenParentOrder(currentRecord.parentOrderID)
                        } label: {
                            Image(systemName: "creditcard.fill")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(FulfillmentTokens.inkPrimary)
                                .frame(width: 52, height: 52)
                                .background(Color(uiColor: .ppElevatedSurface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(FulfillmentTokens.hairline, lineWidth: 1)
                                )
                                .shadow(color: Color.black.opacity(0.06), radius: 6, x: 0, y: 3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Language.get("Fulfillment_View_Parent_Order", alter: "فتح الطلب في المدفوعات"))
                    }
                } else {
                    // Terminal / Completed / Read-Only State: Balanced Command Capsule
                    HStack(spacing: 12) {
                        // Status Badge on Leading
                        HStack(spacing: 10) {
                            ZStack {
                                Circle()
                                    .fill(currentRecord.statusTone.opacity(0.14))
                                    .frame(width: 38, height: 38)
                                Image(systemName: currentRecord.statusSymbol)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(currentRecord.statusTone)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(currentRecord.displayStatus)
                                    .font(AdminType.subheadlineBold)
                                    .foregroundStyle(currentRecord.statusTone)
                                Text(Language.isRTL() ? "تم إغلاق دورة التنفيذ" : "Fulfillment cycle finalized")
                                    .font(AdminType.caption2)
                                    .foregroundStyle(FulfillmentTokens.inkSecondary)
                            }
                        }

                        Spacer(minLength: 8)

                        // Parent Order Navigation Button on Trailing
                        if !currentRecord.parentOrderID.isEmpty {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                pushedParentOrderID = currentRecord.parentOrderID
                                onOpenParentOrder(currentRecord.parentOrderID)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "creditcard.fill")
                                        .font(.system(size: 13, weight: .bold))
                                    Text(Language.isRTL() ? "سجل المدفوعات والطلب" : "Payment & Order")
                                        .font(AdminType.captionBold)
                                    Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                                        .font(.system(size: 10, weight: .bold))
                                }
                                .foregroundStyle(FulfillmentTokens.inkPrimary)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(Color(uiColor: .ppElevatedSurface), in: Capsule())
                                .overlay(Capsule().stroke(FulfillmentTokens.hairline, lineWidth: 1))
                                .shadow(color: Color.black.opacity(0.06), radius: 6, x: 0, y: 2)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Language.get("Fulfillment_View_Parent_Order", alter: "فتح الطلب في المدفوعات"))
                        }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 52)
                }
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(uiColor: .ppElevatedSurface).opacity(0.92))
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.45), Color.white.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.08), radius: 18, x: 0, y: 8)
            .shadow(color: currentRecord.statusTone.opacity(0.16), radius: 12, x: 0, y: 4)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .background(
            LinearGradient(
                colors: [
                    FulfillmentTokens.canvas.opacity(0.0),
                    FulfillmentTokens.canvas.opacity(0.7),
                    FulfillmentTokens.canvas.opacity(0.95)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    // Event listener logic
    private func startListeningEvents() {
        guard eventsListener == nil else { return }
        let generation = UUID()
        eventsListenerGeneration = generation
        isLoadingEvents = true
        eventsError = nil
        eventsFromCache = true
        eventsListener = PPFulfillmentService.shared().observeFulfillmentEventsWithMetadata(record.id) { rawEvents, fromCache, error in
            var list: [FulfillmentEventSnapshot] = []
            if error == nil {
                for (idx, dict) in (rawEvents ?? []).enumerated() {
                    let stringDict = (dict as? [String: Any]) ?? [:]
                    let docID = stringDict["id"] as? String ?? "\(idx)"
                    list.append(FulfillmentEventSnapshot(dict: stringDict, docID: docID))
                }
            }
            Task { @MainActor in
                guard eventsListenerGeneration == generation else { return }
                self.isLoadingEvents = false
                if let error {
                    self.eventsError = FulfillmentListViewModel.userFriendlyErrorMessage(error)
                    // Never retain staff-only audit history after authority loss.
                    if FulfillmentListViewModel.isAuthorityLoss(error) { self.events = [] }
                    return
                }
                self.eventsError = nil
                self.eventsFromCache = fromCache
                self.events = list
            }
        }
    }

    private func restartEventsListener() {
        stopListeningEvents()
        startListeningEvents()
    }

    private func startRecordListener() {
        guard recordListener == nil else { return }
        let generation = UUID()
        recordListenerGeneration = generation
        isRecordLive = false
        recordReadError = nil
        recordListener = PPFulfillmentService.shared().observeFulfillment(record.id) { rawRecord, fromCache, pending, error in
            Task { @MainActor in
                guard recordListenerGeneration == generation else { return }
                guard error == nil, let rawRecord else {
                    isRecordLive = false
                    recordReadError = error.map(FulfillmentListViewModel.userFriendlyErrorMessage)
                        ?? Language.get("Fulfillment_Record_Unavailable", alter: "لم يعد سجل التنفيذ متاحاً.")
                    liveRecord = nil
                    events = []
                    stopListeningEvents()
                    return
                }
                liveRecord = FulfillmentRecordSnapshot(record: rawRecord)
                isRecordLive = !fromCache && !pending
                recordReadError = nil
            }
        }
    }

    private func stopRecordListener() {
        recordListenerGeneration = UUID()
        recordListener?.remove()
        recordListener = nil
        isRecordLive = false
    }

    private func restartRecordListener() {
        stopRecordListener()
        startRecordListener()
        restartEventsListener()
    }

    private func stopListeningEvents() {
        eventsListenerGeneration = UUID()
        eventsListener?.remove()
        eventsListener = nil
    }
}

private struct DossierLedgerRow: View {
    let title: String
    let value: String
    var isBold: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(AdminType.caption2)
                .foregroundStyle(FulfillmentTokens.inkTertiary)
            Text(value)
                .font(isBold ? AdminType.headline : AdminType.subheadlineBold)
                .foregroundStyle(isBold ? FulfillmentTokens.primary : FulfillmentTokens.inkPrimary)
                .monospacedDigit()
        }
    }
}

// MARK: - Subviews: Sovereign Admin Fulfillment Override Terminal

struct FulfillmentOverrideView: View {
    let record: FulfillmentRecordSnapshot
    var isPushMode: Bool = true
    var onDismiss: () -> Void
    /// The first argument is the server-reconciled status that must be used as
    /// the callable's optimistic-concurrency precondition.
    var onCommit: (String, String, String, String?, Bool, @escaping @Sendable (FulfillmentOverrideCommitResult) -> Void) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var targetStatus: String = ""
    @State private var reason: String = ""
    @State private var internalNote: String = ""
    @State private var notifyCustomer: Bool = true
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?
    @State private var hasCopiedRef: Bool = false
    @State private var showDestructiveConfirmation: Bool = false
    @State private var refreshedRecord: FulfillmentRecordSnapshot?
    @State private var isRefreshingLiveRecord: Bool = false
    @State private var requiresLiveRecordRefresh: Bool = false
    @FocusState private var isReasonFocused: Bool

    private var currentRecord: FulfillmentRecordSnapshot {
        refreshedRecord ?? record
    }

    private var allowedTargets: [String] {
        PPFulfillmentService.allowedOverrideTargets(forStatus: currentRecord.status)
    }

    private var selectedTargetMeta: (title: String, desc: String, symbol: String, tone: Color, isDestructive: Bool) {
        statusMeta(for: targetStatus)
    }

    private var currentStatusMeta: (title: String, desc: String, symbol: String, tone: Color, isDestructive: Bool) {
        statusMeta(for: currentRecord.status)
    }

    private var isCommitValid: Bool {
        !targetStatus.isEmpty &&
        !allowedTargets.isEmpty &&
        reason.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 &&
        !isSubmitting &&
        !isRefreshingLiveRecord &&
        !requiresLiveRecordRefresh
    }

    private var statusBarHeight: CGFloat {
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap({ $0.windows })
            .first(where: { $0.isKeyWindow }) {
            return max(window.safeAreaInsets.top, 44)
        }
        return 47
    }

    var body: some View {
        ZStack {
            FulfillmentTokens.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                // Adaptive Header
                if isPushMode {
                    sovereignPushHeader
                } else {
                    sovereignSheetHeader
                }

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        // 1. Operator Authority & Sovereign Security Filament
                        operatorSecurityFilamentCard

                        // 2. State Machine Circuit (Dynamic Before -> Target Hologram)
                        stateTransitionCircuitCard

                        // 3. Standardized Operational Rationale Studio
                        operationalRationaleStudioCard

                        // 4. Customer Notification Broadcast & Live Blueprint
                        customerNotificationBlueprintCard

                        // 5. Operational Impact Breakdown
                        operationalImpactBreakdownCard

                        // 6. Diagnostic Error Recovery Box
                        if let err = errorMessage {
                            errorDiagnosticCard(err)
                        }
                    }
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.top, 14)
                    .padding(.bottom, 150)
                }
            }

            // Floating Glass Safe-Action Pedestal
            safeActionPedestalDock
        }
        .navigationBarHidden(true)
        .ignoresSafeArea(.container, edges: isPushMode ? .top : [])
        .onAppear {
            if targetStatus.isEmpty {
                if let safeTarget = allowedTargets.first(where: { !statusMeta(for: $0).isDestructive }) {
                    targetStatus = safeTarget
                }
            }
        }
        .alert(
            Language.get("Fulfillment_Override_Destructive_Alert_Title", alter: "تأكيد الإجراء الحساس"),
            isPresented: $showDestructiveConfirmation
        ) {
            Button(Language.get("Cancel", alter: "إلغاء"), role: .cancel) {}
            Button(Language.get("Confirm", alter: "تأكيد"), role: .destructive) {
                executeCommit()
            }
        } message: {
            Text(String(
                format: Language.get("Fulfillment_Override_Destructive_Alert_Msg", alter: "أنت على وشك تحويل الطلب إلى حالة حساسة (%@). هل تؤكد المتابعة؟"),
                selectedTargetMeta.title
            ))
        }
    }

    // MARK: - Headers

    private var sovereignPushHeader: some View {
        AdminSovereignNavigationBar(
            title: Language.get("Fulfillment_Override_Terminal_Title", alter: "تعديل مسار التنفيذ الإداري"),
            subtitle: Language.get("Fulfillment_Override_Terminal_Subtitle", alter: "التدخل التشغيلي والتعافي السحابي • Pure Pets"),
            statusDotColor: FulfillmentTokens.crimson,
            onBack: {
                onDismiss()
                dismiss()
            }
        )
    }

    private var sovereignSheetHeader: some View {
        HStack(alignment: .center) {
            Button {
                onDismiss()
                dismiss()
            } label: {
                Text(Language.get("Cancel", alter: "إلغاء"))
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(FulfillmentTokens.crimson)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(FulfillmentTokens.crimsonSoft, in: Capsule())
            }

            Spacer()

            VStack(spacing: 2) {
                Text(Language.get("Fulfillment_Override_Terminal_Title", alter: "تعديل مسار التنفيذ الإداري"))
                    .font(AdminType.headline)
                    .foregroundStyle(FulfillmentTokens.inkPrimary)
                Text(currentRecord.parentOrderNumber)
                    .font(AdminType.caption2)
                    .foregroundStyle(FulfillmentTokens.inkTertiary)
                    .monospacedDigit()
            }

            Spacer()

            Color.clear
                .frame(width: 54, height: 32)
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, 14)
        .background(AdminSurface.surface)
        .overlay(Divider().background(FulfillmentTokens.hairline), alignment: .bottom)
    }

    // MARK: - 1. Operator Authority & Sovereign Security Filament

    private var operatorSecurityFilamentCard: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(FulfillmentTokens.crimson)
                    Text(Language.get("Fulfillment_Override_Operator_Role", alter: "المسؤول التشغيلي"))
                        .font(AdminType.captionBold)
                        .foregroundStyle(FulfillmentTokens.crimson)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(FulfillmentTokens.crimsonSoft, in: Capsule())

                Spacer()

                HStack(spacing: 5) {
                    Circle()
                        .fill(FulfillmentTokens.emerald)
                        .frame(width: 6, height: 6)
                    Text(Language.get("Fulfillment_Override_Security_Banner", alter: "تدخل سيادي موثق • تدقيق أمني 256-bit"))
                        .font(AdminType.caption2Bold)
                        .foregroundStyle(FulfillmentTokens.inkSecondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(FulfillmentTokens.surfaceSecondary, in: Capsule())
            }

            Divider().background(FulfillmentTokens.hairline)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Language.get("Fulfillment_Ref", alter: "مرجع التنفيذ"))
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkTertiary)

                    Button {
                        UIPasteboard.general.string = currentRecord.parentOrderNumber
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation { hasCopiedRef = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            withAnimation { hasCopiedRef = false }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(currentRecord.parentOrderNumber)
                                .font(.system(size: 16, weight: .heavy, design: .monospaced))
                                .foregroundStyle(FulfillmentTokens.inkPrimary)
                            Image(systemName: hasCopiedRef ? "checkmark.circle.fill" : "doc.on.doc.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(hasCopiedRef ? FulfillmentTokens.emerald : FulfillmentTokens.primary)
                        }
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(currentRecord.customerName)
                            .font(AdminType.captionBold)
                            .foregroundStyle(FulfillmentTokens.inkPrimary)
                            .lineLimit(1)
                        Image(systemName: "person.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(FulfillmentTokens.primary)
                    }

                    HStack(spacing: 5) {
                        Text(currentRecord.storeName)
                            .font(AdminType.caption2)
                            .foregroundStyle(FulfillmentTokens.inkSecondary)
                            .lineLimit(1)
                        Image(systemName: currentRecord.isPlatformOwned ? "building.2.fill" : "storefront.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(currentRecord.isPlatformOwned ? FulfillmentTokens.indigo : FulfillmentTokens.amber)
                    }
                }
            }
        }
        .padding(16)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous)
                .stroke(FulfillmentTokens.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.03), radius: 6, y: 2)
    }

    // MARK: - 2. State Machine Circuit (Dynamic Before -> Target Hologram)

    private var stateTransitionCircuitCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "point.3.filled.connected.trianglepath.dotted")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(FulfillmentTokens.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Fulfillment_Override_Circuit_Title", alter: "مخطط مسار الحالة التشغيلية"))
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(FulfillmentTokens.inkPrimary)
                    Text(Language.get("Fulfillment_Override_Circuit_Subtitle", alter: "الانتقال المباشر من الحالة الراهنة إلى المرحلة المستهدفة"))
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkSecondary)
                }
            }

            // Holographic Bridge Row
            HStack(spacing: 12) {
                // Current State
                VStack(spacing: 6) {
                    Text(Language.get("Fulfillment_Override_Current_State", alter: "الحالة الراهنة"))
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkTertiary)

                    HStack(spacing: 6) {
                        Image(systemName: currentStatusMeta.symbol)
                            .font(.system(size: 12, weight: .bold))
                        Text(currentStatusMeta.title)
                            .font(AdminType.captionBold)
                    }
                    .foregroundStyle(currentStatusMeta.tone)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(currentStatusMeta.tone.opacity(0.12), in: Capsule())
                    .overlay(Capsule().stroke(currentStatusMeta.tone.opacity(0.3), lineWidth: 0.8))
                }
                .frame(maxWidth: .infinity)

                // Pulse Transition Beam
                VStack(spacing: 3) {
                    Image(systemName: Language.isRTL() ? "arrow.left" : "arrow.right")
                        .font(.system(size: 16, weight: .black))
                        .foregroundStyle(selectedTargetMeta.tone)

                    Text("OVERRIDE")
                        .font(.system(size: 8, weight: .heavy, design: .monospaced))
                        .foregroundStyle(FulfillmentTokens.inkTertiary)
                }
                .padding(.horizontal, 4)

                // Target State
                VStack(spacing: 6) {
                    Text(Language.get("Fulfillment_Override_Target_State", alter: "الحالة المستهدفة"))
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkTertiary)

                    if targetStatus.isEmpty {
                        Text(Language.get("Fulfillment_Override_Select_Target_Prompt", alter: "اختر الحالة"))
                            .font(AdminType.captionBold)
                            .foregroundStyle(FulfillmentTokens.inkTertiary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(FulfillmentTokens.surfaceSecondary, in: Capsule())
                    } else {
                        HStack(spacing: 6) {
                            Image(systemName: selectedTargetMeta.symbol)
                                .font(.system(size: 12, weight: .bold))
                            Text(selectedTargetMeta.title)
                                .font(AdminType.captionBold)
                        }
                        .foregroundStyle(selectedTargetMeta.tone)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(selectedTargetMeta.tone.opacity(0.14), in: Capsule())
                        .overlay(Capsule().stroke(selectedTargetMeta.tone.opacity(0.4), lineWidth: 1))
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .padding(12)
            .background(FulfillmentTokens.surfaceSecondary.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Target Options Grid
            if allowedTargets.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(FulfillmentTokens.neutral)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(Language.get("Fulfillment_Override_No_Targets_Title", alter: "حالة نهائية مقفلة"))
                            .font(AdminType.subheadlineBold)
                            .foregroundStyle(FulfillmentTokens.inkPrimary)
                        Text(Language.get("Fulfillment_Override_No_Targets_Desc", alter: "وصل هذا الطلب إلى حالة نهائية أو مسار تسليم نشط لا يقبل التعديل الإداري المباشر منعاً للتضارب المالي وحماية لسجلات الأسطول."))
                            .font(AdminType.caption)
                            .foregroundStyle(FulfillmentTokens.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14)
                .background(FulfillmentTokens.neutralSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(FulfillmentTokens.neutral.opacity(0.3), lineWidth: 1))
            } else {
                VStack(spacing: 8) {
                    ForEach(allowedTargets, id: \.self) { statusKey in
                        let meta = statusMeta(for: statusKey)
                        let isSelected = targetStatus == statusKey

                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                targetStatus = statusKey
                            }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: meta.symbol)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(meta.tone)
                                    .frame(width: 38, height: 38)
                                    .background(meta.tone.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(meta.title)
                                            .font(AdminType.subheadlineBold)
                                            .foregroundStyle(FulfillmentTokens.inkPrimary)

                                        if meta.isDestructive {
                                            HStack(spacing: 3) {
                                                Image(systemName: "exclamationmark.triangle.fill")
                                                Text(Language.get("HighRisk", alter: "حساس"))
                                            }
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(FulfillmentTokens.crimson)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(FulfillmentTokens.crimsonSoft, in: Capsule())
                                        }
                                    }

                                    Text(meta.desc)
                                        .font(AdminType.caption2)
                                        .foregroundStyle(FulfillmentTokens.inkSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }

                                Spacer()

                                ZStack {
                                    Circle()
                                        .stroke(isSelected ? meta.tone : FulfillmentTokens.hairline, lineWidth: isSelected ? 2 : 1.5)
                                        .frame(width: 20, height: 20)

                                    if isSelected {
                                        Circle()
                                            .fill(meta.tone)
                                            .frame(width: 10, height: 10)
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                isSelected ? meta.tone.opacity(0.06) : FulfillmentTokens.surface,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(isSelected ? meta.tone.opacity(0.5) : FulfillmentTokens.hairline, lineWidth: isSelected ? 1.5 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous)
                .stroke(FulfillmentTokens.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.03), radius: 6, y: 2)
    }

    // MARK: - 3. Standardized Operational Rationale Studio

    private var operationalRationaleStudioCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "signature")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(FulfillmentTokens.indigo)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(Language.get("Fulfillment_Override_Reason_Section", alter: "سبب التدخل والرقابة الإدارية"))
                            .font(AdminType.subheadlineBold)
                            .foregroundStyle(FulfillmentTokens.inkPrimary)
                        Text("*")
                            .font(AdminType.headline)
                            .foregroundStyle(FulfillmentTokens.crimson)
                    }

                    Text(Language.get("Fulfillment_Override_Reason_Section_Sub", alter: "وثيقة إلزامية تسجل في سجل العمليات السيادية"))
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkSecondary)
                }
            }

            // Quick Preset Chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    let presets = [
                        Language.get("Fulfillment_Override_Preset_Driver", alter: "تعذر التواصل مع السائق"),
                        Language.get("Fulfillment_Override_Preset_Stock", alter: "نفاد المخزون لدى المزود"),
                        Language.get("Fulfillment_Override_Preset_Customer", alter: "طلب مباشر من العميل"),
                        Language.get("Fulfillment_Override_Preset_Delay", alter: "تأخر في التحضير التشغيلي"),
                        Language.get("Fulfillment_Override_Preset_Address", alter: "تصحيح العنوان والمنطقة"),
                        Language.get("Fulfillment_Override_Preset_Reschedule", alter: "إعادة جدولة الاستلام")
                    ]

                    ForEach(presets, id: \.self) { preset in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            if reason.isEmpty {
                                reason = preset
                            } else if !reason.contains(preset) {
                                reason = "\(reason) - \(preset)"
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "plus.circle.fill")
                                    .font(.system(size: 10))
                                Text(preset)
                                    .font(AdminType.caption2Bold)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(FulfillmentTokens.primarySoft, in: Capsule())
                            .foregroundStyle(FulfillmentTokens.primary)
                            .overlay(Capsule().stroke(FulfillmentTokens.primary.opacity(0.3), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 2)
            }

            // Multiline Editor Container
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    if reason.isEmpty {
                        Text(Language.get("Fulfillment_Override_Reason_Placeholder", alter: "اكتب سبب التعديل بالتفصيل للتدقيق الأمني والعمليات..."))
                            .font(AdminType.subheadline)
                            .foregroundStyle(FulfillmentTokens.inkTertiary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 12)
                            .allowsHitTesting(false)
                    }

                    TextEditor(text: $reason)
                        .font(AdminType.subheadline)
                        .focused($isReasonFocused)
                        .frame(minHeight: 80)
                        .padding(8)
                        .background(Color.clear)
                        .onChange(of: reason) { val in
                            if val.count > 256 {
                                reason = String(val.prefix(256))
                            }
                        }
                }
                .background(FulfillmentTokens.surfaceSecondary.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(isReasonFocused ? FulfillmentTokens.primary : FulfillmentTokens.hairline, lineWidth: isReasonFocused ? 1.5 : 1)
                )

                HStack {
                    HStack(spacing: 4) {
                        Image(systemName: reason.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 ? "checkmark.circle.fill" : "exclamationmark.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(reason.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 ? FulfillmentTokens.emerald : FulfillmentTokens.amber)

                        Text(reason.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3
                             ? Language.get("ValidReason", alter: "السبب مكتمل وموثق")
                             : Language.get("ReasonRequired", alter: "مطلوب لتجاوز فحص التدقيق"))
                            .font(AdminType.caption2)
                            .foregroundStyle(reason.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 ? FulfillmentTokens.emerald : FulfillmentTokens.inkTertiary)
                    }

                    Spacer()

                    Text("\(reason.count) / 256")
                        .font(AdminType.caption2)
                        .foregroundStyle(reason.count > 240 ? FulfillmentTokens.crimson : FulfillmentTokens.inkTertiary)
                        .monospacedDigit()
                }
                .padding(.horizontal, 4)
            }

            Divider().background(FulfillmentTokens.hairline)

            // Optional Internal Ops Notes
            VStack(alignment: .leading, spacing: 6) {
                Text(Language.get("Fulfillment_Override_Notes_Section", alter: "ملاحظات تشغيلية داخلية للمناوبة (اختياري)"))
                    .font(AdminType.captionBold)
                    .foregroundStyle(FulfillmentTokens.inkSecondary)

                TextField(
                    Language.get("Fulfillment_Override_Notes_Placeholder", alter: "أي تفاصيل داخلية لفريق العمليات والمناوبة القادمة..."),
                    text: $internalNote
                )
                .font(AdminType.subheadline)
                .padding(10)
                .background(FulfillmentTokens.surfaceSecondary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(FulfillmentTokens.hairline, lineWidth: 1))
            }
        }
        .padding(16)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous)
                .stroke(FulfillmentTokens.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.03), radius: 6, y: 2)
    }

    // MARK: - 4. Customer Notification Broadcast & Live Blueprint

    private var customerNotificationBlueprintCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "bell.badge.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(FulfillmentTokens.primary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Fulfillment_Override_Notify_Title", alter: "إشعار العميل بالتعديل"))
                        .font(AdminType.subheadlineBold)
                        .foregroundStyle(FulfillmentTokens.inkPrimary)
                    Text(Language.get("Fulfillment_Override_Notify_Sub", alter: "إرسال إشعار فوري وتحديث مسار التتبع في تطبيق العميل"))
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkSecondary)
                }

                Spacer()

                Toggle("", isOn: $notifyCustomer)
                    .labelsHidden()
                    .tint(FulfillmentTokens.primary)
            }

            if notifyCustomer {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "iphone.radiowaves.left.and.right")
                            .font(.system(size: 11))
                        Text(Language.get("Fulfillment_Override_Simulated_Notification_Title", alter: "معاينة الإشعار الفوري للعميل"))
                            .font(AdminType.caption2Bold)
                    }
                    .foregroundStyle(FulfillmentTokens.primary)

                    HStack(alignment: .top, spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(LinearGradient(colors: [FulfillmentTokens.primary, Color(red: 1.0, green: 0.3, blue: 0.43)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 32, height: 32)
                            Image(systemName: "pawprint.fill")
                                .font(.system(size: 15, weight: .black))
                                .foregroundStyle(.white)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Pure Pets")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(FulfillmentTokens.inkPrimary)
                                Spacer()
                                Text(Language.get("Time_JustNow", alter: "الآن"))
                                    .font(.system(size: 10))
                                    .foregroundStyle(FulfillmentTokens.inkTertiary)
                            }

                            Text(String(
                                format: Language.get("Fulfillment_Override_Simulated_Notification_Body", alter: "تحديث على طلبك: تم تعديل مسار طلبك [%@] إلى [%@] من قبل إدارة العمليات."),
                                currentRecord.parentOrderNumber,
                                selectedTargetMeta.title
                            ))
                            .font(.system(size: 12))
                            .foregroundStyle(FulfillmentTokens.inkSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        }
                    }
                    .padding(12)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8)
                    )
                    .shadow(color: Color.black.opacity(0.04), radius: 6, y: 2)
                }
                .padding(12)
                .background(FulfillmentTokens.primarySoft.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "bell.slash.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(FulfillmentTokens.amber)
                    Text(Language.get("Fulfillment_Override_Notify_Off_Notice", alter: "تنبيه: لن يتم إرسال أي إشعار للعميل، سيتغير المسار داخلياً فقط."))
                        .font(AdminType.caption2)
                        .foregroundStyle(FulfillmentTokens.inkSecondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(FulfillmentTokens.amberSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(16)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous)
                .stroke(FulfillmentTokens.hairline, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.03), radius: 6, y: 2)
    }

    // MARK: - 5. Operational Impact Breakdown

    private var operationalImpactBreakdownCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "cpu.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(FulfillmentTokens.inkTertiary)
                Text(Language.get("Fulfillment_Override_Impact_Title", alter: "الآثار التشغيلية لهذا الإجراء"))
                    .font(AdminType.captionBold)
                    .foregroundStyle(FulfillmentTokens.inkSecondary)
            }

            VStack(spacing: 6) {
                impactRow(icon: "doc.badge.gearshape.fill", text: Language.get("Fulfillment_Override_Impact_1", alter: "تحديث وثيقة التنفيذ السحابية (FulfillmentOrders)"))
                impactRow(icon: "lock.doc.fill", text: Language.get("Fulfillment_Override_Impact_2", alter: "تسجيل حدث تدقيق أمني غير قابل للتعديل (AuditLogs)"))
                impactRow(icon: "arrow.triangle.2.circlepath.circle.fill", text: Language.get("Fulfillment_Override_Impact_3", alter: "إعادة احتساب وتزامن ملخص الطلب الأب (Orders)"))
            }
        }
        .padding(14)
        .background(FulfillmentTokens.surfaceSecondary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func impactRow(icon: String, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(FulfillmentTokens.primary)
            Text(text)
                .font(AdminType.caption2)
                .foregroundStyle(FulfillmentTokens.inkSecondary)
            Spacer()
        }
    }

    // MARK: - 6. Error Diagnostic Box

    private func errorDiagnosticCard(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.octagon.fill")
                .font(.system(size: 20))
                .foregroundStyle(FulfillmentTokens.crimson)

            VStack(alignment: .leading, spacing: 4) {
                Text(Language.get("Error", alter: "تعذر تنفيذ العملية"))
                    .font(AdminType.subheadlineBold)
                    .foregroundStyle(FulfillmentTokens.crimson)
                Text(error)
                    .font(AdminType.caption)
                    .foregroundStyle(FulfillmentTokens.inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if requiresLiveRecordRefresh {
                    Divider()
                        .padding(.vertical, 4)

                    if isRefreshingLiveRecord {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(FulfillmentTokens.primary)
                            Text(Language.get("Fulfillment_Override_ConflictReloading", alter: "جارٍ تحديث حالة التنفيذ المباشرة…"))
                                .font(AdminType.caption2Bold)
                                .foregroundStyle(FulfillmentTokens.inkSecondary)
                        }
                        .accessibilityElement(children: .combine)
                    } else {
                        Button(action: refreshLiveRecordAfterConflict) {
                            Label(
                                Language.get("Fulfillment_Override_ConflictRetry", alter: "تحديث الحالة المباشرة"),
                                systemImage: "arrow.clockwise.circle.fill"
                            )
                            .font(AdminType.captionBold)
                            .foregroundStyle(FulfillmentTokens.primary)
                            .frame(minHeight: FulfillmentTokens.touchTarget)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(Language.get("Fulfillment_Override_ConflictRetry_Hint", alter: "يجلب الحالة الحالية من الخادم قبل السماح بمحاولة جديدة"))
                    }
                }
            }
            Spacer()
        }
        .padding(14)
        .background(FulfillmentTokens.crimsonSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(FulfillmentTokens.crimson.opacity(0.35), lineWidth: 1))
    }

    // MARK: - Floating Safe-Action Pedestal Dock

    private var safeActionPedestalDock: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 10) {
                if !isCommitValid {
                    HStack(spacing: 6) {
                        Image(systemName: targetStatus.isEmpty ? "arrow.triangle.branch" : "pencil.line")
                            .font(.system(size: 11, weight: .semibold))
                        Text(targetStatus.isEmpty
                             ? Language.get("Fulfillment_Override_Hint_Select_Target", alter: "يرجى تحديد المرحلة المستهدفة للمتابعة")
                             : (reason.trimmingCharacters(in: .whitespacesAndNewlines).count < 3
                                ? Language.get("Fulfillment_Override_Hint_Enter_Reason", alter: "يرجى كتابة سبب التعديل (3 أحرف على الأقل) للاعتماد")
                                : ""))
                            .font(AdminType.caption2Bold)
                    }
                    .foregroundStyle(FulfillmentTokens.inkTertiary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(FulfillmentTokens.surfaceSecondary, in: Capsule())
                    .transition(.opacity)
                }

                Button {
                    if selectedTargetMeta.isDestructive {
                        showDestructiveConfirmation = true
                    } else {
                        executeCommit()
                    }
                } label: {
                    HStack(spacing: 10) {
                        if isSubmitting {
                            ProgressView()
                                .tint(.white)
                        } else {
                            Image(systemName: targetStatus.isEmpty ? "arrow.triangle.branch" : selectedTargetMeta.symbol)
                                .font(.system(size: 16, weight: .bold))

                            VStack(spacing: 2) {
                                Text(Language.get("Fulfillment_Override_Submit_CTA", alter: "تأكيد وتطبيق التعديل الإداري"))
                                    .font(AdminType.subheadlineBold)

                                Text(Language.get("Fulfillment_Override_Submit_Sub", alter: "اعتماد فوري مع توثيق الرقابة"))
                                    .font(.system(size: 10, weight: .medium))
                                    .opacity(0.85)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(
                        isCommitValid
                            ? (selectedTargetMeta.isDestructive
                               ? LinearGradient(colors: [FulfillmentTokens.crimson, Color(red: 0.8, green: 0.15, blue: 0.15)], startPoint: .leading, endPoint: .trailing)
                               : LinearGradient(colors: [FulfillmentTokens.primary, Color(red: 1.0, green: 0.3, blue: 0.43)], startPoint: .leading, endPoint: .trailing))
                            : LinearGradient(colors: [AdminSurface.control, AdminSurface.control], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .foregroundStyle(isCommitValid ? Color.white : AdminSurface.secondaryText)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(isCommitValid ? Color.clear : Color(uiColor: .ppSurfaceBorder).opacity(0.6), lineWidth: 0.75)
                    )
                    .shadow(
                        color: isCommitValid
                            ? (selectedTargetMeta.isDestructive ? FulfillmentTokens.crimson.opacity(0.35) : FulfillmentTokens.primary.opacity(0.35))
                            : Color.clear,
                        radius: 8,
                        y: 3
                    )
                }
                .disabled(!isCommitValid)
                .buttonStyle(.plain)
            }
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .background(
                AdminSurface.surface
                    .shadow(color: Color.black.opacity(0.06), radius: 12, y: -4)
                    .ignoresSafeArea(edges: .bottom)
            )
            .overlay(
                Rectangle()
                    .fill(FulfillmentTokens.hairline)
                    .frame(height: 0.75),
                alignment: .top
            )
        }
    }

    private func executeCommit() {
        let cleanReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanReason.isEmpty, !targetStatus.isEmpty, !requiresLiveRecordRefresh, !isRefreshingLiveRecord else { return }

        isSubmitting = true
        errorMessage = nil

        onCommit(currentRecord.status, targetStatus, cleanReason, internalNote.isEmpty ? nil : internalNote, notifyCustomer) { result in
            Task { @MainActor in
                self.isSubmitting = false
                switch result {
                case .succeeded:
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    onDismiss()
                    dismiss()
                case .conflict(let requiresLiveRecordReload):
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    if requiresLiveRecordReload {
                        beginLiveRecordConflictRecovery()
                    } else {
                        errorMessage = Language.get("Fulfillment_OverrideConflict", alter: "تغيرت حالة التنفيذ قبل تطبيق هذا الأمر. راجع الحالة المباشرة قبل المحاولة مرة أخرى.")
                    }
                case .denied:
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    errorMessage = Language.get("Fulfillment_OverridePermissionDenied", alter: "ليس لديك صلاحية لتنفيذ هذا التعديل الإداري.")
                case .invalid:
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    errorMessage = Language.get("Fulfillment_OverrideInvalid", alter: "لم يعد أمر التنفيذ صالحاً. راجع الحالة المختارة والمعلومات المطلوبة.")
                case .blocked(let message):
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    errorMessage = message
                case .stale:
                    errorMessage = Language.get("Fulfillment_Command_Unconfirmed", alter: "لم تتأكد الحالة بعد. أعد المحاولة للتحقق بأمان من الإجراء نفسه.")
                case .failed:
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                    errorMessage = Language.get("Fulfillment_OverrideFailed", alter: "تعذر إكمال أمر التنفيذ. أبقِ هذا السجل مفتوحاً وتحقق من الحالة المباشرة قبل المحاولة مرة أخرى.")
                }
            }
        }
    }

    private func beginLiveRecordConflictRecovery() {
        targetStatus = ""
        showDestructiveConfirmation = false
        requiresLiveRecordRefresh = true
        errorMessage = Language.get("Fulfillment_OverrideConflict", alter: "تغيرت حالة التنفيذ قبل تطبيق هذا الأمر. راجع الحالة المباشرة قبل المحاولة مرة أخرى.")
        refreshLiveRecordAfterConflict()
    }

    private func refreshLiveRecordAfterConflict() {
        guard requiresLiveRecordRefresh, !isRefreshingLiveRecord else { return }
        isRefreshingLiveRecord = true
        PPFulfillmentService.shared().refreshFulfillmentFromServer(record.id) { rawRecord, error in
            Task { @MainActor in
                self.isRefreshingLiveRecord = false
                guard error == nil, let rawRecord = rawRecord else {
                    self.errorMessage = Language.get("Fulfillment_Override_ConflictRefreshFailed", alter: "تعذر تحديث الحالة المباشرة. تحقق من الاتصال ثم حاول مرة أخرى.")
                    return
                }
                self.refreshedRecord = FulfillmentRecordSnapshot(record: rawRecord)
                self.requiresLiveRecordRefresh = false
                self.targetStatus = ""
                self.errorMessage = Language.get("Fulfillment_OverrideConflict", alter: "تغيرت حالة التنفيذ قبل تطبيق هذا الأمر. راجع الحالة المباشرة قبل المحاولة مرة أخرى.")
            }
        }
    }

    private func statusMeta(for statusKey: String) -> (title: String, desc: String, symbol: String, tone: Color, isDestructive: Bool) {
        switch statusKey {
        case "accepted":
            return (
                Language.get("Fulfillment_Status_Accepted", alter: "تم القبول"),
                Language.get("Fulfillment_Status_Accepted_Desc", alter: "قبول الطلب من المتجر والبدء في دورة التجهيز"),
                "hand.thumbsup.fill",
                FulfillmentTokens.blue,
                false
            )
        case "preparing", "processing", "in_progress":
            return (
                Language.get("Fulfillment_Status_Preparing", alter: "قيد التجهيز"),
                Language.get("Fulfillment_Status_Preparing_Desc", alter: "الطلب قيد التجهيز والتغليف في مستودع المتجر"),
                "gearshape.2.fill",
                FulfillmentTokens.blue,
                false
            )
        case "ready_for_pickup":
            return (
                Language.get("Fulfillment_Status_ReadyForPickup", alter: "جاهز للاستلام"),
                Language.get("Fulfillment_Status_ReadyForPickup_Desc", alter: "اكتمال التجهيز وبانتظار وصول مندوب التوصيل"),
                "shippingbox.fill",
                FulfillmentTokens.indigo,
                false
            )
        case "delivery_requested":
            return (
                Language.get("Fulfillment_Status_DeliveryRequested", alter: "تم طلب التوصيل"),
                Language.get("Fulfillment_Status_DeliveryRequested_Desc", alter: "تم إرسال طلب استدعاء لأسطول التوصيل المعتمد"),
                "person.badge.shield.checkmark.fill",
                FulfillmentTokens.indigo,
                false
            )
        case "delivery_assigned":
            return (
                Language.get("Fulfillment_Status_DeliveryAssigned", alter: "تم تعيين مندوب"),
                Language.get("Fulfillment_Status_DeliveryAssigned_Desc", alter: "تم تعيين مندوب توصيل لاستلام الشحنة"),
                "person.badge.shield.checkmark.fill",
                Color.purple,
                false
            )
        case "awaiting_handover":
            return (
                Language.get("Fulfillment_Status_AwaitingHandover", alter: "بانتظار التسليم"),
                Language.get("Fulfillment_Status_AwaitingHandover_Desc", alter: "المندوب وصل للمتجر وبانتظار تسليم البضاعة"),
                "clock.badge.checkmark.fill",
                Color.purple,
                false
            )
        case "handed_over":
            return (
                Language.get("Fulfillment_Status_HandedOver", alter: "تم التسليم للمندوب"),
                Language.get("Fulfillment_Status_HandedOver_Desc", alter: "تم تسليم الشحنة للمندوب بنجاح وبدء الرحلة"),
                "shippingbox.and.arrow.backward.fill",
                Color.purple,
                false
            )
        case "in_transit":
            return (
                Language.get("Fulfillment_Status_InTransit", alter: "في الطريق للعميل"),
                Language.get("Fulfillment_Status_InTransit_Desc", alter: "الشحنة في الطريق إلى عنوان العميل النهائي"),
                "box.truck.badge.clock.fill",
                Color.purple,
                false
            )
        case "cancelled":
            return (
                Language.get("Fulfillment_Status_Cancelled", alter: "إلغاء الطلب"),
                Language.get("Fulfillment_Status_Cancelled_Desc", alter: "إلغاء التنفيذ بالكامل وإعادة احتساب الطلب الأب"),
                "xmark.octagon.fill",
                FulfillmentTokens.crimson,
                true
            )
        case "rejected":
            return (
                Language.get("Fulfillment_Status_Rejected", alter: "رفض الطلب"),
                Language.get("Fulfillment_Status_Rejected_Desc", alter: "رفض التنفيذ من قبل الإدارة مع إشعار المتجر"),
                "xmark.circle.fill",
                FulfillmentTokens.crimson,
                true
            )
        default:
            return (
                statusKey.replacingOccurrences(of: "_", with: " ").capitalized,
                Language.get("Fulfillment_Status_Generic_Desc", alter: "تحديث الحالة إلى هذه المرحلة التشغيلية"),
                "arrow.triangle.branch",
                FulfillmentTokens.primary,
                false
            )
        }
    }
}

// Backward-compatibility wrapper so existing modal call sites remain functional
private struct FulfillmentOverrideModal: View {
    let record: FulfillmentRecordSnapshot
    let onCommit: (String, String, String, String?, Bool, @escaping @Sendable (FulfillmentOverrideCommitResult) -> Void) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        FulfillmentOverrideView(
            record: record,
            isPushMode: false,
            onDismiss: { dismiss() },
            onCommit: onCommit
        )
    }
}

// MARK: - Subviews: Filter & Sort Sheet

private struct FulfillmentFilterSheet: View {
    @Binding var selectedMode: String
    @Binding var onlyUrgent: Bool
    @Binding var sortOption: FulfillmentSortOption
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var activeFilterCount: Int {
        (selectedMode == "all" ? 0 : 1) + (onlyUrgent ? 1 : 0) + (sortOption == .newest ? 0 : 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Language.get("Fulfillment_Filter_Options_Title", alter: "Filter and sort"))
                        .font(AdminType.title3Bold)
                    Text(activeFilterCount == 0 ? Language.get("Fulfillment_Filter_Default_Desc", alter: "All orders") : "\(activeFilterCount) " + Language.get("Fulfillment_Filter_Active_Plural", alter: "Active filters"))
                        .font(AdminType.caption).foregroundStyle(FulfillmentTokens.inkSecondary)
                }
                Spacer(minLength: 4)
                Button { dismiss() } label: {
                    Text(Language.get("Done", alter: "Done")).font(AdminType.subheadlineBold)
                        .foregroundStyle(.white).padding(.horizontal, 16).frame(minHeight: 44)
                        .background(FulfillmentTokens.primary, in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain)
            }
            .padding(16).background(FulfillmentTokens.surface)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    filterTitle("Fulfillment_Filter_Scope", "Work scope", "building.2")
                    VStack(spacing: 0) {
                        optionRow(Language.get("All", alter: "All"), symbol: "square.grid.2x2", selected: selectedMode == "all") { selectedMode = "all" }
                        Divider().padding(.horizontal, 14)
                        optionRow(Language.get("Fulfillment_Mode_Platform", alter: "Platform"), symbol: "building.2", selected: selectedMode == "platform") { selectedMode = "platform" }
                        Divider().padding(.horizontal, 14)
                        optionRow(Language.get("Fulfillment_Mode_Partner", alter: "Partner"), symbol: "storefront", selected: selectedMode == "partner") { selectedMode = "partner" }
                    }.background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: 16))
                    filterTitle("Fulfillment_Filter_Urgency", "Urgency", "clock.badge.exclamationmark")
                    Toggle(isOn: $onlyUrgent) {
                        Label(Language.get("Fulfillment_SLA_Urgent", alter: "Overdue SLA"), systemImage: "exclamationmark.circle")
                            .font(AdminType.bodyBold)
                    }.tint(FulfillmentTokens.crimson).padding(14)
                        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: 16))
                    filterTitle("Fulfillment_Sort_Title", "Sort order", "arrow.up.arrow.down")
                    VStack(spacing: 0) {
                        ForEach(FulfillmentSortOption.allCases) { option in
                            optionRow(option.title, symbol: "arrow.up.arrow.down", selected: sortOption == option) { sortOption = option }
                            if option != FulfillmentSortOption.allCases.last { Divider().padding(.horizontal, 14) }
                        }
                    }.background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: 16))
                    if activeFilterCount > 0 {
                        Button {
                            selectedMode = "all"
                            onlyUrgent = false
                            sortOption = .newest
                        } label: {
                            Label(Language.get("Fulfillment_Filter_Reset_All", alter: "Reset filters"), systemImage: "arrow.counterclockwise")
                                .font(AdminType.bodyBold).foregroundStyle(FulfillmentTokens.crimson)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(FulfillmentTokens.crimsonSoft, in: RoundedRectangle(cornerRadius: 14))
                        }.buttonStyle(.plain)
                    }
                }.padding(16)
            }
        }
        .background(FulfillmentTokens.canvas.ignoresSafeArea())
    }

    private func filterTitle(_ key: String, _ fallback: String, _ symbol: String) -> some View {
        Label(Language.get(key, alter: fallback), systemImage: symbol)
            .font(AdminType.captionBold).foregroundStyle(FulfillmentTokens.inkSecondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func optionRow(_ title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(FulfillmentTokens.inkSecondary)
                    .frame(width: 24).accessibilityHidden(true)
                Text(title).font(AdminType.body).foregroundStyle(FulfillmentTokens.inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20)).foregroundStyle(selected ? FulfillmentTokens.primary : FulfillmentTokens.inkTertiary)
                    .accessibilityHidden(true)
            }.padding(.horizontal, 14).frame(minHeight: 52)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Sovereign Filter Header View

private struct FulfillmentFilterSovereignHeaderView: View {
    @Binding var selectedMode: String
    @Binding var onlyUrgent: Bool
    @Binding var sortOption: FulfillmentSortOption
    let hasActiveFilters: Bool
    let activeFilterCount: Int
    let onResetAll: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Tactile Modal Grabber Handle
            Capsule()
                .fill(Color(uiColor: .tertiaryLabel).opacity(0.35))
                .frame(width: 36, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 8)

            // Executive Command Bar
            HStack(spacing: 12) {
                // Leading: Tactile Squircle Filter Orb + Indicator
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    FulfillmentTokens.primary,
                                    AdminSurface.primaryPressed
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 42, height: 42)
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.2), lineWidth: 0.8)
                        )
                        .shadow(color: FulfillmentTokens.primary.opacity(0.22), radius: 6, x: 0, y: 2)

                    Image(systemName: "slider.horizontal.2.square.on.square")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 42, height: 42)

                    // Dynamic Active State Dot
                    if hasActiveFilters {
                        Circle()
                            .fill(FulfillmentTokens.emerald)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().stroke(AdminSurface.surface, lineWidth: 2))
                            .offset(x: 2, y: -2)
                            .transition(.scale.combined(with: .opacity))
                    }
                }

                // Title & Intelligent Status Subtitle
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Fulfillment_Filter_Options_Title", alter: "خيارات التصفية والفرز"))
                        .font(AdminType.headlineBold)
                        .foregroundStyle(FulfillmentTokens.inkPrimary)
                        .lineLimit(1)
                        .multilineTextAlignment(.leading)

                    if hasActiveFilters {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(FulfillmentTokens.emerald)
                                .frame(width: 6, height: 6)

                            let countLabel = activeFilterCount == 1
                                ? Language.get("Fulfillment_Filter_Active_Single", alter: "فلتر واحد نشط")
                                : "\(activeFilterCount) " + Language.get("Fulfillment_Filter_Active_Plural", alter: "فلاتر نشطة")

                            Text(countLabel)
                                .font(AdminType.caption2Bold)
                                .foregroundStyle(FulfillmentTokens.emerald)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(FulfillmentTokens.emeraldSoft, in: Capsule())
                        .overlay(Capsule().strokeBorder(FulfillmentTokens.emerald.opacity(0.3), lineWidth: 0.75))
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    } else {
                        Text(Language.get("Fulfillment_Filter_Default_Desc", alter: "عرض جميع الطلبات (الافتراضي)"))
                            .font(AdminType.caption2)
                            .foregroundStyle(FulfillmentTokens.inkSecondary)
                            .lineLimit(1)
                            .multilineTextAlignment(.leading)
                            .transition(.opacity)
                    }
                }

                Spacer(minLength: 8)

                // Trailing Action Cluster: Quick Reset + Done Button
                HStack(spacing: 8) {
                    if hasActiveFilters {
                        Button {
                            UINotificationFeedbackGenerator().notificationOccurred(.warning)
                            onResetAll()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.counterclockwise")
                                    .font(.system(size: 11, weight: .bold))
                                Text(Language.get("Reset", alter: "إعادة ضبط"))
                                    .font(AdminType.captionBold)
                            }
                            .foregroundStyle(FulfillmentTokens.crimson)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6.5)
                            .background(FulfillmentTokens.crimsonSoft, in: Capsule())
                            .overlay(Capsule().strokeBorder(FulfillmentTokens.crimson.opacity(0.25), lineWidth: 0.75))
                        }
                        .buttonStyle(.plain)
                        .transition(.asymmetric(
                            insertion: .scale(scale: 0.85).combined(with: .opacity),
                            removal: .scale(scale: 0.85).combined(with: .opacity)
                        ))
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        onDismiss()
                    } label: {
                        Text(Language.get("Done", alter: "تم"))
                            .font(AdminType.subheadlineBold)
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .background(
                                LinearGradient(
                                    colors: [
                                        FulfillmentTokens.primary,
                                        AdminSurface.primaryPressed
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                in: Capsule()
                            )
                            .shadow(color: FulfillmentTokens.primary.opacity(0.25), radius: 5, x: 0, y: 2)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.top, 4)
            .padding(.bottom, hasActiveFilters ? 6 : 10)

            // Dynamic Active-Chips Shelf
            if hasActiveFilters {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        if selectedMode != "all" {
                            FilterActiveTagChip(
                                icon: selectedMode == "platform" ? "shippingbox.fill" : "building.2.crop.circle",
                                title: selectedMode == "platform"
                                    ? Language.get("Fulfillment_Mode_Platform_Short", alter: "مستودع المنصة")
                                    : Language.get("Fulfillment_Mode_Partner_Short", alter: "المتاجر والشركاء"),
                                tint: FulfillmentTokens.indigo
                            ) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    selectedMode = "all"
                                }
                            }
                        }

                        if onlyUrgent {
                            FilterActiveTagChip(
                                icon: "exclamationmark.triangle.fill",
                                title: Language.get("Fulfillment_SLA_Urgent_Short", alter: "متأخر عن SLA"),
                                tint: FulfillmentTokens.crimson
                            ) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    onlyUrgent = false
                                }
                            }
                        }

                        if sortOption != .newest {
                            FilterActiveTagChip(
                                icon: "arrow.up.arrow.down",
                                title: sortOption.title,
                                tint: FulfillmentTokens.amber
                            ) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    sortOption = .newest
                                }
                            }
                        }
                    }
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.vertical, 2)
                }
                .padding(.bottom, 8)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            AdminSurface.surface.opacity(0.96)
                .background(.ultraThinMaterial)
        )
        .overlay(
            Divider()
                .background(FulfillmentTokens.hairline),
            alignment: .bottom
        )
        .shadow(color: Color.black.opacity(0.03), radius: 6, x: 0, y: 3)
    }
}

// MARK: - Active Filter Tag Chip

private struct FilterActiveTagChip: View {
    let icon: String
    let title: String
    let tint: Color
    let onRemove: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onRemove()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(AdminType.caption2Bold)
                    .lineLimit(1)
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(tint.opacity(0.7))
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(tint.opacity(0.1), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.25), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Shimmer Placeholder

private struct ShimmerCardPlaceholder: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(FulfillmentTokens.surfaceSecondary)
                    .frame(width: 120, height: 16)
                Spacer()
                RoundedRectangle(cornerRadius: 12)
                    .fill(FulfillmentTokens.surfaceSecondary)
                    .frame(width: 70, height: 22)
            }
            RoundedRectangle(cornerRadius: 6)
                .fill(FulfillmentTokens.surfaceSecondary)
                .frame(width: 200, height: 14)
            RoundedRectangle(cornerRadius: 6)
                .fill(FulfillmentTokens.surfaceSecondary)
                .frame(height: 34)
        }
        .padding(16)
        .background(FulfillmentTokens.surface, in: RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: FulfillmentTokens.cornerCard, style: .continuous).stroke(FulfillmentTokens.hairline))
    }
}

// MARK: - Identifiable String Helper

private struct IdentifiableString: Identifiable {
    let id: String
}
