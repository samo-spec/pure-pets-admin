//
//  ChatsView.swift
//  PurePetsAdmin
//
//  Native SwiftUI support-chats command surface, replacing the embedded legacy
//  PPChatsViewController UIKit stack.
//
//  Backend authority is unchanged and reproduced verbatim from the legacy
//  implementation:
//    • List:     Chats where conversationType in ["user_support","support"],
//                orderBy lastMessageAt desc, limit 100, live snapshot listener.
//    • Thread:   Chats/{id} doc listener + Chats/{id}/Messages orderBy timestamp
//                desc limit 200, live snapshot listener, displayed oldest→newest.
//    • Mutations: the single callable `supportChatCommand` in us-central1 with a
//                30s timeout and actions mark_read | send_staff_reply | transition.
//                No direct Firestore writes are ever performed from the client.
//    • Identity: the client never stamps official-vs-staff identity; the server
//                owns that projection and every audit write.
//    • Permissions: support.view gates reading, support.manage gates replying,
//                status transitions and mark_read.
//

import SwiftUI
import UIKit
import AVFoundation
import AVKit
import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions
import FirebaseStorage

// MARK: - Backend Contract Constants

private enum SupportContract {
    static let chatsCollection = "Chats"
    static let messagesCollection = "Messages"
    static let conversationTypes = ["user_support", "support", "provider_support"]
    static let listLimit = 100
    static let messageLimit = 200

    static let callableName = "supportChatCommand"
    static let callableRegion = "us-central1"
    static let callableTimeout: TimeInterval = 30.0

    static let officialSupportUserID = "PUIDPOFFICILAL20262214"
    static let officialActorKey = "support:official"

    static let sourceApp = "admin_ios"
    static let sourcePlatform = "ios"
    static let transitionReason = "admin_status_change"
}

private func supportText(_ key: String, _ fallback: String) -> String {
    Language.get(key, alter: fallback)
}

private func supportTrimmed(_ value: Any?) -> String {
    guard let string = value as? String else { return "" }
    return string.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func supportDate(_ value: Any?) -> Date? {
    if let date = value as? Date { return date }
    if let timestamp = value as? Timestamp { return timestamp.dateValue() }
    return nil
}

private func supportRelativeDate(_ date: Date?) -> String {
    guard let date else { return "" }
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .short
    formatter.locale = Locale(identifier: Language.isRTL() ? "ar" : "en")
    return formatter.localizedString(for: date, relativeTo: Date())
}

// MARK: - Support Status

/// The four server statuses, plus a passthrough for any value the server may
/// introduce later. Legacy behaviour is preserved exactly: an empty status is
/// Waiting, an unrecognised status renders as "Support", counts as not-open,
/// and cannot be transitioned away from.
enum SupportStatus: Equatable, Hashable, Sendable {
    case waiting
    case active
    case resolved
    case closed
    case unknown(String)

    static let selectable: [SupportStatus] = [.waiting, .active, .resolved, .closed]

    init(raw: Any?) {
        let value = supportTrimmed(raw).lowercased()
        switch value {
        case "", "waiting_for_agent": self = .waiting
        case "active": self = .active
        case "resolved": self = .resolved
        case "closed": self = .closed
        default: self = .unknown(value)
        }
    }

    var wireValue: String {
        switch self {
        case .waiting: return "waiting_for_agent"
        case .active: return "active"
        case .resolved: return "resolved"
        case .closed: return "closed"
        case .unknown(let raw): return raw
        }
    }

    var title: String {
        switch self {
        case .waiting: return supportText("SupportChats_Status_Waiting", "انتظار")
        case .active: return supportText("SupportChats_Status_Active", "نشطة")
        case .resolved: return supportText("SupportChats_Status_Resolved", "تم الحل")
        case .closed: return supportText("SupportChats_Status_Closed", "مغلقة")
        case .unknown: return supportText("SupportChats_Status_Support", "الدعم")
        }
    }

    var tint: Color {
        switch self {
        case .resolved: return Color(uiColor: .ppSuccess)
        case .closed: return Color(uiColor: .ppTextSecondary)
        case .active: return Color(uiColor: .ppInfo)
        case .waiting, .unknown: return Color(uiColor: .ppPrimary)
        }
    }

    var symbol: String {
        switch self {
        case .waiting: return "clock.badge.exclamationmark"
        case .active: return "bubble.left.and.bubble.right.fill"
        case .resolved: return "checkmark.seal.fill"
        case .closed: return "archivebox.fill"
        case .unknown: return "lifepreserver"
        }
    }

    /// Counted by the "Open" hero metric.
    var isOpen: Bool {
        switch self {
        case .waiting, .active: return true
        case .resolved, .closed, .unknown: return false
        }
    }

    /// Legacy rule: only resolved and closed block replying.
    var allowsReply: Bool {
        switch self {
        case .resolved, .closed: return false
        case .waiting, .active, .unknown: return true
        }
    }

    /// Legacy transition matrix, preserved exactly.
    func canTransition(to next: SupportStatus) -> Bool {
        if self == next { return true }
        switch self {
        case .waiting, .active:
            return SupportStatus.selectable.contains(next)
        case .resolved:
            return next == .active || next == .closed
        case .closed:
            return next == .active
        case .unknown:
            return false
        }
    }
}

// MARK: - Chat Context Model

struct SupportContextMetaItem: Sendable, Equatable, Hashable, Identifiable {
    var id: String { "\(label)-\(value)" }
    let label: String
    let value: String
}

/// A customer-selected label from supportChatCommand. Never used for authorization.
enum SupportInquiryTopic: String, Sendable {
    case general, account, app, feedback

    var title: String {
        switch self {
        case .general: return supportText("SupportTopic_General", "استفسار عام")
        case .account: return supportText("SupportTopic_Account", "حساب العميل")
        case .app: return supportText("SupportTopic_App", "استخدام التطبيق")
        case .feedback: return supportText("SupportTopic_Feedback", "اقتراح أو ملاحظة")
        }
    }

    var category: String { supportText("SupportTopic_Category", "دعم عام") }
}

struct SupportChatContextDescriptor: Equatable, Sendable {
    enum Category: String, Sendable {
        case order
        case petListing
        case adoption
        case hotelStay
        case serviceBooking
        case appScreen
        case customerIntelligence
        case generalSupport

        var iconName: String {
            switch self {
            case .order: return "bag.fill"
            case .petListing: return "pawprint.fill"
            case .adoption: return "heart.text.square.fill"
            case .hotelStay: return "bed.double.fill"
            case .serviceBooking: return "cross.case.fill"
            case .appScreen: return "arrow.triangle.turn.up.right.diamond.fill"
            case .generalSupport: return "bubble.left.and.bubble.right"
            case .customerIntelligence: return "person.crop.circle.badge.checkmark"
            }
        }

        var localizedCategoryName: String {
            switch self {
            case .order: return supportText("SupportContext_Cat_Order", "طلب شراء")
            case .petListing: return supportText("SupportContext_Cat_PetAd", "إعلان حيوان")
            case .adoption: return supportText("SupportContext_Cat_Adoption", "طلب تبني")
            case .hotelStay: return supportText("SupportContext_Cat_Hotel", "حجز فندقي")
            case .serviceBooking: return supportText("SupportContext_Cat_Service", "خدمة بيطرية")
            case .appScreen: return supportText("SupportContext_Cat_AppScreen", "نقطة انطلاق")
            case .generalSupport: return supportText("SupportTopic_Category", "دعم عام")
            case .customerIntelligence: return supportText("SupportContext_Cat_CustomerRadar", "سجل العميل")
            }
        }

        var accentColor: Color {
            switch self {
            case .order: return Color(red: 0.94, green: 0.44, blue: 0.28)
            case .petListing: return Color(red: 0.25, green: 0.65, blue: 0.85)
            case .adoption: return Color(red: 0.88, green: 0.35, blue: 0.55)
            case .hotelStay: return Color(red: 0.60, green: 0.45, blue: 0.88)
            case .serviceBooking: return Color(red: 0.30, green: 0.75, blue: 0.65)
            case .appScreen: return Color(red: 0.88, green: 0.62, blue: 0.22)
            case .generalSupport, .customerIntelligence: return Color(uiColor: .ppPrimary)
            }
        }
    }

    let category: Category
    let title: String
    let referenceId: String
    let primaryMetric: String
    let statusText: String
    let statusColor: Color
    let originScreen: String
    let platform: String
    let metadataItems: [SupportContextMetaItem]
    let rawEntityId: String
}

// MARK: - Structured Order Card Model

struct SupportOrderCard: Equatable, Hashable, Sendable {
    let orderId: String
    let orderNumber: String
    let status: String
    let deliveryStatus: String
    let paymentStatus: String
    let totalAmount: Double
    let currency: String
    let itemCount: Int
    let firstItemTitle: String
    let firstItemImageUrl: String
    let attachedBy: String

    init?(data: Any?) {
        guard let map = data as? [String: Any] else { return nil }
        let oid = supportTrimmed(map["orderId"])
        guard !oid.isEmpty else { return nil }
        orderId = oid
        let ordNum = supportTrimmed(map["orderNumber"])
        orderNumber = ordNum.isEmpty ? oid : ordNum
        status = supportTrimmed(map["status"])
        deliveryStatus = supportTrimmed(map["deliveryStatus"])
        paymentStatus = supportTrimmed(map["paymentStatus"])
        totalAmount = (map["totalAmount"] as? NSNumber)?.doubleValue ?? 0.0
        let rawCurr = supportTrimmed(map["currency"])
        currency = rawCurr.isEmpty ? "QAR" : rawCurr
        itemCount = max(0, (map["itemCount"] as? NSNumber)?.intValue ?? 0)
        firstItemTitle = supportTrimmed(map["firstItemTitle"])
        firstItemImageUrl = supportTrimmed(map["firstItemImageUrl"])
        attachedBy = supportTrimmed(map["attachedBy"])
    }

    var formattedTotal: String {
        let localizedCurr = (currency.uppercased() == "QAR" && Language.isRTL()) ? "ر.ق" : currency
        return String(format: "%.2f %@", totalAmount, localizedCurr)
    }

    var formattedItemCount: String {
        if itemCount <= 1 {
            return supportText("SupportChats_OrderCardSingleItem", "صنف واحد")
        }
        return String(format: supportText("SupportChats_OrderCardItemsFormat", "%d أصناف"), itemCount)
    }

    var statusDisplay: (title: String, color: Color) {
        switch status.lowercased() {
        case "pending", "awaiting_payment":
            return (supportText("OrderStatus_Pending", "بانتظار الدفع"), Color(red: 0.88, green: 0.62, blue: 0.22))
        case "processing", "preparing", "preparing_for_shipment":
            return (supportText("OrderStatus_Processing", "قيد التجهيز"), Color(red: 0.25, green: 0.65, blue: 0.85))
        case "ready", "ready_for_pickup", "ready_for_delivery":
            return (supportText("OrderStatus_Ready", "جاهز للتسليم"), Color(red: 0.30, green: 0.75, blue: 0.65))
        case "in_transit", "shipped", "out_for_delivery":
            return (supportText("OrderStatus_InTransit", "في الطريق إلى العميل"), Color(uiColor: .ppPrimary))
        case "completed", "delivered":
            return (supportText("OrderStatus_Delivered", "تم التوصيل بنجاح"), Color(uiColor: .ppSuccess))
        case "cancelled", "rejected":
            return (supportText("OrderStatus_Cancelled", "ملغي"), Color(uiColor: .ppError))
        default:
            return (status.isEmpty ? supportText("OrderStatus_Active", "طلب نشط") : status, Color(uiColor: .ppPrimary))
        }
    }
}

// MARK: - Thread Model

/// Sendable projection of a `Chats` document. Every field the legacy screen read
/// is captured here so nothing crosses an actor boundary as a raw dictionary.
struct SupportThread: Identifiable, Equatable, Sendable {
    let id: String
    let displayName: String
    let lastMessage: String
    let status: SupportStatus
    let isUnread: Bool
    let date: Date?
    let lastMessageID: String
    let lifecycleVersion: Int
    let sourcePlatform: String
    let supportTopic: SupportInquiryTopic?
    let activeOrderCard: SupportOrderCard?
    let customerID: String
    let contextType: String
    let contextID: String
    let orderID: String
    let sourceScreen: String
    let sourceEntityID: String
    let initialCustomerPhotoURL: String
    let assignedTo: String
    let assignedAgentName: String
    let isPartnerSupport: Bool
    let providerID: String
    let partnerBusinessName: String

    init(data: [String: Any], documentID: String, currentUID: String) {
        id = documentID
        lastMessage = SupportThread.preview(data: data)
        status = SupportStatus(raw: data["supportStatus"])
        let convType = supportTrimmed(data["conversationType"]).lowercased()
        let partnerFlag = convType == "provider_support" || documentID.hasPrefix("provider_support_")
        isPartnerSupport = partnerFlag
        let businessName = supportTrimmed(data["partnerBusinessName"])
        partnerBusinessName = businessName
        let resolvedName = SupportThread.customerDisplayName(data: data, currentUID: currentUID)
        displayName = businessName.isEmpty ? resolvedName : businessName
        isUnread = SupportThread.isUnread(data: data, currentUID: currentUID)
        date = supportDate(data["lastMessageAt"]) ?? supportDate(data["timestamp"])
        let projectedID = supportTrimmed(data["lastMessageId"])
        lastMessageID = projectedID.isEmpty ? supportTrimmed(data["lastProjectedMessageId"]) : projectedID
        lifecycleVersion = (data["supportLifecycleVersion"] as? NSNumber)?.intValue ?? 0
        sourcePlatform = supportTrimmed(data["sourcePlatform"])
        supportTopic = SupportInquiryTopic(rawValue: supportTrimmed(data["supportTopic"]))
        activeOrderCard = SupportOrderCard(data: data["activeOrderCard"])
        let rawAssignee = supportTrimmed(data["assignedTo"])
        assignedTo = rawAssignee == SupportContract.officialSupportUserID ? "" : rawAssignee
        assignedAgentName = assignedTo.isEmpty ? "" : supportTrimmed(data["assignedAgentName"])

        let cid = SupportThread.resolveCustomerID(data: data, currentUID: currentUID)
        customerID = cid
        let rawProv = supportTrimmed(data["providerId"])
        providerID = rawProv.isEmpty ? (partnerFlag ? cid : "") : rawProv
        let rawCType = supportTrimmed(data["contextType"]).isEmpty ? supportTrimmed(data["conversationType"]) : supportTrimmed(data["contextType"])
        contextType = rawCType
        contextID = supportTrimmed(data["contextId"]).isEmpty ? supportTrimmed(data["contextID"]) : supportTrimmed(data["contextId"])
        let rawOrd = activeOrderCard?.orderId
            ?? (supportTrimmed(data["orderId"]).isEmpty ? supportTrimmed(data["orderNumber"]) : supportTrimmed(data["orderId"]))
        orderID = rawOrd.isEmpty ? supportTrimmed(data["orderID"]) : rawOrd
        sourceScreen = supportTrimmed(data["sourceScreen"])
        sourceEntityID = supportTrimmed(data["sourceEntityId"]).isEmpty ? supportTrimmed(data["sourceEntityID"]) : supportTrimmed(data["sourceEntityId"])

        var photo = supportTrimmed(data["customerPhotoURL"])
        if photo.isEmpty { photo = supportTrimmed(data["userImage"]) }
        if photo.isEmpty { photo = supportTrimmed(data["photoURL"]) }
        if photo.isEmpty, let memberPhotos = data["memberPhotos"] as? [String: Any], !cid.isEmpty {
            photo = supportTrimmed(memberPhotos[cid])
        }
        initialCustomerPhotoURL = photo
    }

    /// Include the localized topic and category without changing the server query.
    var searchBlob: String {
        [displayName, partnerBusinessName, lastMessage, status.title, sourcePlatform, id,
         isPartnerSupport ? supportText("SupportChats_PartnerBadge", "شريك برو") : "",
         supportTopic?.category ?? "", supportTopic?.title ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    var relativeDate: String { supportRelativeDate(date) }

    // MARK: Legacy helpers reproduced verbatim

    /// `PPChatsIsSupportOfficialSender`
    static func isOfficialSender(data: [String: Any]) -> Bool {
        let actorKeys = ["lastMessageSenderActorKey", "senderActorKey", "visibleSenderActorKey"]
        for key in actorKeys {
            let value = supportTrimmed(data[key])
            if !value.isEmpty {
                return value == SupportContract.officialActorKey
            }
        }
        let senderID = supportTrimmed(data["senderID"]).isEmpty
            ? supportTrimmed(data["senderId"])
            : supportTrimmed(data["senderID"])
        return senderID == SupportContract.officialSupportUserID
    }

    private static func preview(data: [String: Any]) -> String {
        let text = supportTrimmed(data["lastMessage"])
        if text == "__pp_message_unsent__" { return SupportMessage.unsentText }
        let type = (data["lastMessageType"] as? NSNumber)?.intValue ?? 0
        guard [1, 2, 3, 4, 5, 10].contains(type) else { return text }
        return SupportMessage.displayText(data: ["text": text, "type": type])
    }

    static func isUnread(data: [String: Any], currentUID: String) -> Bool {
        guard !isOfficialSender(data: data) else { return false }
        // Media and stickers can be unread without a text caption. Older
        // documents may only provide the original sender and receipt fields.
        if let unread = data["supportUnread"] as? Bool { return unread }
        guard !preview(data: data).isEmpty else { return false }
        guard supportTrimmed(data["lastReadActorKey"]) != SupportContract.officialActorKey else { return false }
        let staffUID = currentUID.trimmingCharacters(in: .whitespacesAndNewlines)
        return supportTrimmed(data["lastReadBy"]) != staffUID
    }

    /// `PPChatsResolveCustomerID` — skips the official support UID and the staff UID.
    static func resolveCustomerID(data: [String: Any], currentUID: String) -> String {
        let staffUID = currentUID.trimmingCharacters(in: .whitespacesAndNewlines)
        func eligible(_ value: String) -> Bool {
            !value.isEmpty && value != SupportContract.officialSupportUserID && value != staffUID
        }

        for key in ["customerId", "customerID", "userId", "userID", "targetUid"] {
            let value = supportTrimmed(data[key])
            if eligible(value) { return value }
        }
        for key in ["participantUids", "members"] {
            if let list = data[key] as? [Any] {
                for entry in list {
                    let value = supportTrimmed(entry)
                    if eligible(value) { return value }
                }
            }
        }
        for key in ["senderID", "senderId", "receiverID", "receiverId"] {
            let value = supportTrimmed(data[key])
            if eligible(value) { return value }
        }
        return ""
    }

    /// `PPChatsCustomerDisplayName` — first non-empty wins.
    static func customerDisplayName(data: [String: Any], currentUID: String) -> String {
        let customerID = resolveCustomerID(data: data, currentUID: currentUID)
        if let names = data["memberNames"] as? [String: Any], !customerID.isEmpty {
            let mapped = supportTrimmed(names[customerID])
            if !mapped.isEmpty { return mapped }
        }
        for key in ["customerName", "displayName", "name"] {
            let value = supportTrimmed(data[key])
            if !value.isEmpty { return value }
        }
        if customerID.count >= 8 { return String(customerID.prefix(8)) }
        return supportText("SupportChats_CustomerFallback", "عميل")
    }
}

// MARK: - Message Model

struct SupportMessage: Identifiable, Equatable, Sendable {
    let id: String
    let messageType: Int
    let text: String
    let captionText: String
    let isOfficial: Bool
    let isDeleted: Bool
    let date: Date?
    let isSticker: Bool
    var fileURL: String?
    let thumbnailURL: String?
    let stickerStoragePath: String?
    let mimeType: String?
    let mediaDuration: TimeInterval
    let mediaWidth: Double
    let mediaHeight: Double
    let fileSize: Int
    let waveform: [Double]
    let orderCard: SupportOrderCard?
    let systemEvent: String
    let systemAgentName: String

    static var unsentText: String {
        supportText("SupportChats_MessageUnsent", "تم سحب الرسالة")
    }

    init(data: [String: Any], documentID: String) {
        id = documentID
        let rawType = (data["type"] as? NSNumber)?.intValue ?? 0
        messageType = rawType
        let kind = supportTrimmed(data["kind"]).lowercased()
        let path = supportTrimmed(data["stickerStoragePath"])
        let fURL = supportTrimmed(data["fileURL"]).isEmpty ? supportTrimmed(data["file_url"]) : supportTrimmed(data["fileURL"])
        let tURL = supportTrimmed(data["thumbnailURL"]).isEmpty ? supportTrimmed(data["thumbnail_url"]) : supportTrimmed(data["thumbnailURL"])
        let mime = supportTrimmed(data["mimeType"]).isEmpty ? supportTrimmed(data["mime_type"]) : supportTrimmed(data["mimeType"])

        let withdrawn = (data["isDeleted"] as? Bool) == true || (data["is_deleted"] as? Bool) == true
        isDeleted = withdrawn
        isSticker = !withdrawn && (rawType == 10 || kind == "sticker" ||
            path.hasPrefix("stickers/") || path.hasPrefix("sticker/"))
        fileURL = withdrawn || fURL.isEmpty ? nil : fURL
        thumbnailURL = withdrawn || tURL.isEmpty ? nil : tURL
        stickerStoragePath = withdrawn || path.isEmpty ? nil : path
        mimeType = withdrawn || mime.isEmpty ? nil : mime
        mediaDuration = (data["mediaDuration"] as? NSNumber)?.doubleValue
            ?? (data["media_duration"] as? NSNumber)?.doubleValue
            ?? 0
        mediaWidth = (data["mediaWidth"] as? NSNumber)?.doubleValue
            ?? (data["media_width"] as? NSNumber)?.doubleValue
            ?? 0
        mediaHeight = (data["mediaHeight"] as? NSNumber)?.doubleValue
            ?? (data["media_height"] as? NSNumber)?.doubleValue
            ?? 0
        fileSize = (data["fileSize"] as? NSNumber)?.intValue
            ?? (data["file_size"] as? NSNumber)?.intValue
            ?? 0
        if !withdrawn, let rawWave = data["waveform"] as? [Any] {
            waveform = rawWave.compactMap { ($0 as? NSNumber)?.doubleValue }
        } else {
            waveform = []
        }
        orderCard = withdrawn ? nil : SupportOrderCard(data: data["orderCard"])
        systemEvent = supportTrimmed(data["systemEvent"])
        systemAgentName = supportTrimmed(data["systemAgentName"])
        let rawPrimaryText = supportTrimmed(data["text"]).isEmpty ? supportTrimmed(data["message"]) : supportTrimmed(data["text"])
        captionText = withdrawn ? "" : rawPrimaryText
        text = withdrawn ? Self.unsentText : SupportMessage.displayText(data: data)
        isOfficial = rawType == 5 ? false : SupportThread.isOfficialSender(data: data)
        date = supportDate(data["timestamp"]) ?? supportDate(data["createdAt"])
    }

    var isSystem: Bool { !isDeleted && messageType == 5 }
    var isImage: Bool { !isDeleted && messageType == 1 && (fileURL?.isEmpty == false) }
    var isAudio: Bool { !isDeleted && messageType == 2 && (fileURL?.isEmpty == false) }
    var isVideo: Bool { !isDeleted && messageType == 3 && (fileURL?.isEmpty == false) }
    var isFile: Bool { !isDeleted && messageType == 4 && (fileURL?.isEmpty == false) }
    var hasOrderCard: Bool { !isDeleted && orderCard != nil }

    var formattedDuration: String {
        let totalSeconds = max(0, Int(mediaDuration.rounded()))
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    var formattedFileSize: String {
        guard fileSize > 0 else { return "" }
        return ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file)
    }

    var relativeDate: String { supportRelativeDate(date) }

    /// `PPChatsMessageDisplayText` — text wins regardless of type; otherwise the
    /// integer `type` selects a localized placeholder.
    static func displayText(data: [String: Any]) -> String {
        let rawType = (data["type"] as? NSNumber)?.intValue ?? 0
        let kind = supportTrimmed(data["kind"]).lowercased()
        let path = supportTrimmed(data["stickerStoragePath"])
        if rawType == 10 || kind == "sticker" || (!path.isEmpty && (path.hasPrefix("stickers/") || path.hasPrefix("sticker/"))) {
            let primary = supportTrimmed(data["text"])
            if !primary.isEmpty && primary != "🐾" { return primary }
            return supportText("SupportChats_MessageSticker", "ملصق")
        }

        let primary = supportTrimmed(data["text"])
        if !primary.isEmpty { return primary }
        let secondary = supportTrimmed(data["message"])
        if !secondary.isEmpty { return secondary }

        switch rawType {
        case 1: return supportText("SupportChats_MessageImage", "رسالة صورة")
        case 2: return supportText("SupportChats_MessageAudio", "رسالة صوتية")
        case 3: return supportText("SupportChats_MessageVideo", "رسالة فيديو")
        case 4: return supportText("SupportChats_MessageFile", "رسالة ملف")
        case 5: return supportText("SupportChats_MessageSystem", "رسالة نظام")
        case 10: return supportText("SupportChats_MessageSticker", "ملصق")
        default: return supportText("SupportChats_MessageFallback", "لا توجد رسائل بعد.")
        }
    }
}

// MARK: - Callable Bridge

/// Sendable slice of the callable response the client is allowed to consume.
private struct SupportCommandResult: Sendable {
    let supportStatus: String?
    let lifecycleVersion: Int?
    let assignedTo: String?
    let isStale: Bool
}

private struct SupportCommandFailure: Error, Sendable {
    let message: String
    let isAssignedToOther: Bool
    let assignedTo: String
}

private enum SupportCommand {
    /// Single mutation entry point. Mirrors the legacy callable exactly.
    static func invokeDetailed(
        payload: sending [String: Any],
        completion: @escaping @Sendable (Result<SupportCommandResult, SupportCommandFailure>) -> Void
    ) {
        let callable = Functions
            .functions(region: SupportContract.callableRegion)
            .httpsCallable(SupportContract.callableName)
        callable.timeoutInterval = SupportContract.callableTimeout
        callable.call(payload) { result, error in
            if let error {
                let nsError = error as NSError
                let details = nsError.userInfo[FunctionsErrorDetailsKey] as? [String: Any] ?? [:]
                let detailCode = supportTrimmed(details["code"])
                let assigned = supportTrimmed(details["assignedTo"])
                let lowerMsg = error.localizedDescription.lowercased()
                let isCollision = detailCode == "SUPPORT_ASSIGNED_TO_OTHER"
                    || lowerMsg.contains("assigned to another staff member")
                completion(.failure(SupportCommandFailure(
                    message: error.localizedDescription,
                    isAssignedToOther: isCollision,
                    assignedTo: assigned
                )))
                return
            }
            let data = result?.data as? [String: Any] ?? [:]
            let status = supportTrimmed(data["supportStatus"])
            let assigned = supportTrimmed(data["assignedTo"])
            completion(.success(SupportCommandResult(
                supportStatus: status.isEmpty ? nil : status,
                lifecycleVersion: (data["supportLifecycleVersion"] as? NSNumber)?.intValue,
                assignedTo: assigned.isEmpty ? nil : assigned,
                isStale: (data["stale"] as? Bool) == true
            )))
        }
    }

    static func invoke(
        payload: sending [String: Any],
        completion: @escaping @Sendable (SupportCommandResult?) -> Void
    ) {
        invokeDetailed(payload: payload) { outcome in
            switch outcome {
            case .success(let value): completion(value)
            case .failure: completion(nil)
            }
        }
    }
}

// MARK: - List View Model

enum SupportInboxChannelFilter: String, CaseIterable, Identifiable, Sendable {
    case all, unread, partners, customers
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return supportText("SupportChats_Filter_All", "الكل")
        case .unread: return supportText("SupportChats_Filter_Unread", "غير مقروءة")
        case .partners: return supportText("SupportChats_Filter_Partners", "الشركاء")
        case .customers: return supportText("SupportChats_Filter_Customers", "العملاء")
        }
    }
}

@MainActor
final class AdminSupportChatsViewModel: ObservableObject {
    @Published private(set) var threads: [SupportThread] = []
    @Published private(set) var filteredThreads: [SupportThread] = []
    @Published var searchText: String = ""
    @Published var channelFilter: SupportInboxChannelFilter = .all

    @Published private(set) var isLoading = true
    @Published private(set) var hasError = false
    @Published private(set) var accessDenied = false
    @Published private(set) var canManage = false
    @Published private(set) var currentUID = ""

    /// Hero metrics are computed over the unfiltered window, so search never
    /// changes the numbers — matching the legacy behaviour.
    @Published private(set) var unreadCount = 0
    @Published private(set) var openCount = 0
    @Published private(set) var partnerCount = 0

    private nonisolated(unsafe) var listener: (any ListenerRegistration)?

    deinit { listener?.remove() }

    // MARK: Permissions

    func start() {
        isLoading = true
        hasError = false

        if let staff = PPStaffAuth.shared().cachedCurrentStaff {
            apply(staff: staff)
            return
        }
        PPStaffAuth.shared().refreshCurrentStaff { [weak self] doc, _ in
            // Project to Sendable values before hopping to the main actor.
            let canView = doc?.hasAnyPermission([kStaffPermSupportView, kStaffPermSupportManage]) ?? false
            let canManage = doc?.hasPermission(kStaffPermSupportManage) ?? false
            let uid = doc?.uid ?? ""
            Task { @MainActor in
                self?.apply(canView: canView, canManage: canManage, staffUID: uid)
            }
        }
    }

    func stop() {
        listener?.remove()
        listener = nil
    }

    private func apply(staff: PPStaffDoc) {
        apply(
            canView: staff.hasAnyPermission([kStaffPermSupportView, kStaffPermSupportManage]),
            canManage: staff.hasPermission(kStaffPermSupportManage),
            staffUID: staff.uid
        )
    }

    private func apply(canView: Bool, canManage: Bool, staffUID: String) {
        let authUID = Auth.auth().currentUser?.uid ?? ""
        currentUID = authUID.isEmpty ? staffUID : authUID
        self.canManage = canManage

        guard canView, !currentUID.isEmpty else {
            listener?.remove()
            listener = nil
            accessDenied = true
            isLoading = false
            threads = []
            filteredThreads = []
            recomputeMetrics()
            return
        }
        accessDenied = false
        startListening()
    }

    // MARK: Firestore

    private func startListening() {
        listener?.remove()
        listener = nil
        isLoading = true
        hasError = false

        let uid = currentUID
        let query = Firestore.firestore()
            .collection(SupportContract.chatsCollection)
            .whereField("conversationType", in: SupportContract.conversationTypes)
            .order(by: "lastMessageAt", descending: true)
            .limit(to: SupportContract.listLimit)

        listener = query.addSnapshotListener { [weak self] snapshot, error in
            let failed = error != nil
            let parsed: [SupportThread] = (snapshot?.documents ?? []).map {
                SupportThread(data: $0.data(), documentID: $0.documentID, currentUID: uid)
            }
            Task { @MainActor in
                guard let self else { return }
                self.isLoading = false
                if failed {
                    self.hasError = true
                    self.threads = []
                    self.filteredThreads = []
                    self.recomputeMetrics()
                    return
                }
                self.hasError = false
                self.threads = parsed
                self.applyFilter()
            }
        }
    }

    func refresh() { start() }

    // MARK: Search + metrics

    func applyFilter() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let scoped: [SupportThread]
        switch channelFilter {
        case .all: scoped = threads
        case .unread: scoped = threads.filter(\.isUnread)
        case .partners: scoped = threads.filter(\.isPartnerSupport)
        case .customers: scoped = threads.filter { !$0.isPartnerSupport }
        }
        if query.isEmpty {
            filteredThreads = scoped
        } else {
            filteredThreads = scoped.filter {
                $0.searchBlob.localizedCaseInsensitiveContains(query)
            }
        }
        recomputeMetrics()
    }

    private func recomputeMetrics() {
        unreadCount = threads.filter(\.isUnread).count
        openCount = threads.filter { $0.status.isOpen }.count
        partnerCount = threads.filter(\.isPartnerSupport).count
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || channelFilter != .all
    }
}

// MARK: - List View

@available(iOS 16.0, *)
struct AdminChatsView: View {
    let initialThreadID: String?
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sizeCategory) private var sizeCategory
    @StateObject private var viewModel = AdminSupportChatsViewModel()
    @State private var selectedThread: SupportThread?
    @State private var didConsumeInitialThread = false

    init(initialThreadID: String? = nil, onDismiss: (() -> Void)? = nil) {
        let clean = initialThreadID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.initialThreadID = (clean?.isEmpty == false) ? clean : nil
        self.onDismiss = onDismiss
    }

    var body: some View {
        chatsContent
            .ignoresSafeArea()
    }

    private var chatsContent: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                headerPill
                identityCard
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.top, AdminSpacing.md)
                threadList
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear { viewModel.start() }
        .onDisappear { viewModel.stop() }
        .onChange(of: viewModel.searchText) { _ in viewModel.applyFilter() }
        .onChange(of: viewModel.channelFilter) { _ in viewModel.applyFilter() }
        .onChange(of: viewModel.threads) { _ in openInitialThreadIfNeeded() }
        .onChange(of: viewModel.isLoading) { _ in openInitialThreadIfNeeded() }
        .background(threadPushLink)
    }

    private func openInitialThreadIfNeeded() {
        guard !didConsumeInitialThread,
              let targetID = initialThreadID,
              !targetID.isEmpty,
              !viewModel.accessDenied,
              !viewModel.currentUID.isEmpty else { return }

        if let matched = viewModel.threads.first(where: { $0.id == targetID }) {
            didConsumeInitialThread = true
            selectedThread = matched
            return
        }
        guard !viewModel.isLoading else { return }
        didConsumeInitialThread = true
        let uid = viewModel.currentUID
        Firestore.firestore()
            .collection(SupportContract.chatsCollection)
            .document(targetID)
            .getDocument { snapshot, _ in
                guard let snapshot, snapshot.exists, let data = snapshot.data() else { return }
                let loaded = SupportThread(data: data, documentID: snapshot.documentID, currentUID: uid)
                Task { @MainActor in
                    selectedThread = loaded
                }
            }
    }

    private var threadPushLink: some View {
        NavigationLink(
            destination: threadDestination,
            isActive: Binding(
                get: { selectedThread != nil },
                set: { isActive in
                    if !isActive {
                        selectedThread = nil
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
    private var threadDestination: some View {
        if let thread = selectedThread {
            SupportThreadView(
                thread: thread,
                currentUID: viewModel.currentUID,
                canManage: viewModel.canManage
            )
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            .navigationBarHidden(true)
        } else {
            EmptyView()
        }
    }

    // MARK: Header

    private var headerPill: some View {
        AdminSovereignNavigationBar(
            title: supportText("Chats", "المحادثات"),
            subtitle: supportText("CommandCenter_Customers_Workspace", "مساحة العملاء • الدعم الفني"),
            statusDotColor: Color(uiColor: .ppSuccess),
            onBack: {
                if let onDismiss { onDismiss() } else { dismiss() }
            }
        ) {
            if !viewModel.canManage && !viewModel.accessDenied {
                Text(supportText("SupportChats_ReadOnly", "عرض فقط"))
                    .font(AdminType.caption2Bold)
                    .foregroundColor(AdminSurface.secondaryText)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(AdminSurface.surface, in: Capsule())
                    .overlay(Capsule().stroke(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8))
            }
        }
    }

    // MARK: Identity + metrics + search

    private var identityCard: some View {
        VStack(spacing: AdminSpacing.md) {
            HStack(alignment: .top, spacing: AdminSpacing.md) {
                Image(systemName: "shield.checkered")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(AdminSurface.primary)
                    .frame(width: 40, height: 40)
                    .background(
                        AdminSurface.primary.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: AdminRadius.small)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(supportText("SupportChats_HeroKicker", "هوية الدعم"))
                        .font(AdminType.caption2Bold)
                        .foregroundColor(AdminSurface.primary)
                    Text(supportText("SupportChats_OfficialName", "دعم بيور بتس الرسمي"))
                        .font(AdminType.headline)
                        .foregroundColor(AdminSurface.primaryText)
                        .lineLimit(2)
                    Text(viewModel.canManage
                         ? supportText("SupportChats_HeroSubtitleManage", "الرد باسم فريق الدعم الرسمي مع حفظ هوية الموظف في سجل التدقيق.")
                         : supportText("SupportChats_HeroSubtitleView", "متابعة محادثات الدعم الرسمية بصلاحية عرض فقط."))
                        .font(AdminType.caption1)
                        .foregroundColor(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            metricsRow

            AdminSearchField(
                text: $viewModel.searchText,
                placeholder: supportText("SupportChats_SearchPlaceholder", "ابحث في محادثات الدعم…")
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: AdminSpacing.xs) {
                    ForEach(SupportInboxChannelFilter.allCases) { filter in
                        let selected = viewModel.channelFilter == filter
                        let count: Int = {
                            switch filter {
                            case .all: return viewModel.threads.count
                            case .unread: return viewModel.unreadCount
                            case .partners: return viewModel.partnerCount
                            case .customers: return max(0, viewModel.threads.count - viewModel.partnerCount)
                            }
                        }()
                        Button {
                            viewModel.channelFilter = filter
                        } label: {
                            HStack(spacing: 4) {
                                Text(filter.title)
                                    .font(AdminType.caption2Bold)
                                Text("(\(count))")
                                    .font(AdminType.caption2)
                            }
                            .foregroundColor(selected ? .white : AdminSurface.primaryText)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 32)
                            .background(
                                selected ? AdminSurface.primary : AdminSurface.control,
                                in: Capsule()
                            )
                            .overlay(
                                Capsule().stroke(selected ? Color.clear : AdminSurface.hairline)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(AdminSpacing.cardPadding)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.card))
        .overlay(RoundedRectangle(cornerRadius: AdminRadius.card).stroke(AdminSurface.hairline))
    }

    @ViewBuilder
    private var metricsRow: some View {
        // Stacks vertically at accessibility text sizes so the numbers never clip.
        if sizeCategory.isAccessibilityCategory {
            VStack(spacing: AdminSpacing.sm) {
                unreadChip
                openChip
            }
        } else {
            HStack(spacing: AdminSpacing.sm) {
                unreadChip
                openChip
            }
        }
    }

    private var unreadChip: some View {
        metricChip(
            title: supportText("SupportChats_HeroMetricUnread", "غير مقروء"),
            value: viewModel.unreadCount,
            tint: Color(uiColor: .ppPrimary),
            symbol: "envelope.badge.fill"
        )
    }

    private var openChip: some View {
        metricChip(
            title: supportText("SupportChats_HeroMetricActive", "مفتوح"),
            value: viewModel.openCount,
            tint: Color(uiColor: .ppInfo),
            symbol: "bubble.left.and.bubble.right.fill"
        )
    }

    private func metricChip(title: String, value: Int, tint: Color, symbol: String) -> some View {
        HStack(spacing: AdminSpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(tint)
            Text(title)
                .font(AdminType.caption1)
                .foregroundColor(AdminSurface.secondaryText)
                .lineLimit(1)
            Spacer(minLength: AdminSpacing.xs)
            Text("\(value)")
                .font(.system(size: 17, weight: .bold).monospacedDigit())
                .foregroundColor(AdminSurface.primaryText)
                .animation(reduceMotion ? nil : AdminAnimation.standard, value: value)
        }
        .padding(.horizontal, AdminSpacing.md)
        .frame(maxWidth: .infinity)
        .frame(minHeight: AdminTouchTarget.minimum)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.small))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(value)")
    }

    // MARK: List + states

    @ViewBuilder
    private var threadList: some View {
        if viewModel.accessDenied {
            stateView(
                symbol: "lock.shield.fill",
                title: supportText("SupportChats_NoAccess", "ليست لديك صلاحية لعرض محادثات الدعم."),
                subtitle: supportText("SupportChats_NoAccess_Subtitle", "اطلب من المالك منح صلاحية support.view أو support.manage.")
            )
        } else if viewModel.isLoading && viewModel.threads.isEmpty {
            VStack(spacing: AdminSpacing.md) {
                ProgressView().tint(AdminSurface.primary)
                Text(supportText("SupportChats_Loading", "جارٍ تحميل محادثات الدعم…"))
                    .font(AdminType.callout)
                    .foregroundColor(AdminSurface.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.hasError {
            VStack(spacing: AdminSpacing.md) {
                stateView(
                    symbol: "wifi.exclamationmark",
                    title: supportText("SupportChats_Error", "تعذر تحميل محادثات الدعم."),
                    subtitle: nil
                )
                Button {
                    viewModel.refresh()
                } label: {
                    Text(supportText("TryAgain", "إعادة المحاولة"))
                        .font(AdminType.captionBold)
                        .padding(.horizontal, AdminSpacing.lg)
                        .frame(minHeight: AdminTouchTarget.minimum)
                }
                .buttonStyle(.borderedProminent)
                .tint(AdminSurface.primary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.filteredThreads.isEmpty {
            stateView(
                symbol: viewModel.isSearching ? "magnifyingglass" : "lifepreserver.fill",
                title: viewModel.isSearching
                    ? supportText("SupportChats_NoResults", "لا توجد محادثات دعم مطابقة.")
                    : supportText("SupportChats_Empty", "لا توجد محادثات دعم بعد."),
                subtitle: viewModel.isSearching
                    ? nil
                    : supportText("SupportChats_Empty_Subtitle", "ستظهر محادثات دعم العملاء الجديدة هنا.")
            )
        } else {
            ScrollView {
                LazyVStack(spacing: AdminSpacing.sm) {
                    ForEach(viewModel.filteredThreads) { thread in
                        Button {
                            selectedThread = thread
                        } label: {
                            SupportThreadRow(thread: thread)
                        }
                        .buttonStyle(SupportRowPressStyle())
                    }
                }
                .padding(.horizontal, AdminSpacing.screenMargin)
                .padding(.vertical, AdminSpacing.md)
            }
            .refreshable { viewModel.refresh() }
        }
    }

    private func stateView(symbol: String, title: String, subtitle: String?) -> some View {
        VStack(spacing: AdminSpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundColor(AdminSurface.secondaryText.opacity(0.5))
            Text(title)
                .font(AdminType.headline)
                .foregroundColor(AdminSurface.primaryText)
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(AdminType.subheadline)
                    .foregroundColor(AdminSurface.secondaryText)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, AdminSpacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// Legacy UIKit host is retained elsewhere; this file no longer embeds it.

private struct SupportRowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.94 : 1)
            .animation(AdminAnimation.fast, value: configuration.isPressed)
    }
}

// MARK: - Thread Row

private struct SupportThreadRow: View {
    let thread: SupportThread

    var body: some View {
        HStack(spacing: AdminSpacing.md) {
            // Unread rail, mirroring the legacy leading indicator bar.
            RoundedRectangle(cornerRadius: 2)
                .fill(thread.isUnread ? thread.status.tint : Color.clear)
                .frame(width: 3)
                .frame(maxHeight: .infinity)

            Image(systemName: thread.isPartnerSupport
                  ? "storefront.fill"
                  : (thread.isUnread ? "exclamationmark.bubble.fill" : "person.crop.circle.fill"))
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(thread.isPartnerSupport ? Color(uiColor: .ppInfo) : thread.status.tint)
                .frame(width: 40, height: 40)
                .background(
                    (thread.isPartnerSupport ? Color(uiColor: .ppInfo) : thread.status.tint).opacity(0.11),
                    in: RoundedRectangle(cornerRadius: AdminRadius.small)
                )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: AdminSpacing.sm) {
                    Text(thread.displayName)
                        .font(AdminType.calloutBold)
                        .foregroundColor(AdminSurface.primaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(thread.relativeDate)
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText)
                        .lineLimit(1)
                }

                if let topic = thread.supportTopic {
                    Text(topic.title)
                        .font(AdminType.caption2Bold)
                        .foregroundColor(AdminSurface.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(thread.lastMessage.isEmpty
                     ? supportText("SupportChats_MessageFallback", "لا توجد رسائل بعد.")
                     : thread.lastMessage)
                    .font(thread.isUnread ? AdminType.footnoteBold : AdminType.footnote)
                    .foregroundColor(AdminSurface.secondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: AdminSpacing.xs) {
                    statusPill
                    if thread.isPartnerSupport {
                        HStack(spacing: 4) {
                            Image(systemName: "storefront.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text(supportText("SupportChats_PartnerBadge", "شريك برو"))
                                .font(AdminType.caption2Bold)
                        }
                        .foregroundColor(Color(uiColor: .ppInfo))
                        .padding(.horizontal, AdminSpacing.sm)
                        .frame(minHeight: 22)
                        .background(Color(uiColor: .ppInfo).opacity(0.12), in: Capsule())
                        .overlay(Capsule().stroke(Color(uiColor: .ppInfo).opacity(0.35)))
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(AdminSpacing.md)
        .background(
            thread.isUnread ? AdminSurface.control : AdminSurface.surface,
            in: RoundedRectangle(cornerRadius: AdminRadius.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.card)
                .stroke(thread.isUnread ? thread.status.tint.opacity(0.35) : AdminSurface.hairline)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityAddTraits(.isButton)
    }

    private var statusPill: some View {
        HStack(spacing: 4) {
            Image(systemName: thread.status.symbol)
                .font(.system(size: 9, weight: .bold))
            Text(thread.status.title)
                .font(AdminType.caption2Bold)
        }
        .foregroundColor(thread.status.tint)
        .padding(.horizontal, AdminSpacing.sm)
        .frame(minHeight: 22)
        .background(thread.status.tint.opacity(0.12), in: Capsule())
        .overlay(Capsule().stroke(thread.status.tint.opacity(0.35)))
    }

    private var accessibilitySummary: String {
        [
            thread.displayName,
            thread.isUnread ? supportText("SupportChats_HeroMetricUnread", "غير مقروء") : "",
            thread.status.title,
            thread.supportTopic?.title ?? "",
            thread.lastMessage,
            thread.relativeDate
        ]
        .filter { !$0.isEmpty }
        .joined(separator: ", ")
    }
}

// MARK: - Thread View Model

@MainActor
final class AdminSupportThreadViewModel: ObservableObject {
    @Published private(set) var messages: [SupportMessage] = []
    @Published private(set) var isLoading = true
    @Published private(set) var hasMessagesError = false

    @Published private(set) var status: SupportStatus
    @Published private(set) var lifecycleVersion: Int
    @Published private(set) var title: String
    @Published private(set) var assignedTo: String
    @Published private(set) var assignedAgentName: String = ""

    @Published var draft: String = ""
    @Published private(set) var isSending = false
    @Published private(set) var isUploadingMedia = false
    @Published private(set) var mediaUploadProgress: Double = 0
    @Published private(set) var isUpdatingStatus = false
    @Published private(set) var isAssigning = false
    @Published var alertMessage: String?

    let threadID: String
    let currentUID: String
    let canManage: Bool
    let customerID: String
    let sourcePlatform: String
    private var currentTopic: SupportInquiryTopic?
    private var activeOrderCard: SupportOrderCard?
    private var contextRevision = 0
    let initialContextType: String
    let initialContextID: String
    let initialOrderID: String
    let initialSourceScreen: String
    let initialSourceEntityID: String

    // Customer Live Enrichment
    @Published private(set) var customerName: String
    @Published private(set) var customerAvatarUrl: String
    @Published private(set) var customerPhone: String = ""
    @Published private(set) var customerEmail: String = ""
    @Published private(set) var customerJoinDate: String = ""
    @Published private(set) var isCustomerVerified: Bool = false

    // Chat Context Intelligence
    @Published private(set) var chatContext: SupportChatContextDescriptor?
    @Published private(set) var isLoadingContext: Bool = false
    @Published var isContextExpanded: Bool = false
    @Published var isShowingCustomerDossier: Bool = false
    @Published var isShowingContextDetail: Bool = false

    private var listenerGeneration = 0
    private var messagesGeneration = 0
    // nil means there is no active unread snapshot. Legacy threads may have an empty ID.
    private var unreadMessageID: String?
    private var lastAcknowledgedID: String?
    private var isMarkingRead = false

    /// Idempotency: a retry of the same text reuses the same messageId.
    private var pendingMessageID = ""
    private var pendingMessageText = ""

    private nonisolated(unsafe) var messagesListener: (any ListenerRegistration)?
    private nonisolated(unsafe) var threadListener: (any ListenerRegistration)?

    init(thread: SupportThread, currentUID: String, canManage: Bool) {
        threadID = thread.id
        self.currentUID = currentUID
        self.canManage = canManage
        status = thread.status
        lifecycleVersion = thread.lifecycleVersion
        title = thread.displayName
        assignedTo = thread.assignedTo
        if !thread.assignedAgentName.isEmpty {
            assignedAgentName = thread.assignedTo == currentUID ? (Language.isRTL() ? "أنت" : "You") : thread.assignedAgentName
        }
        customerID = thread.customerID
        sourcePlatform = thread.sourcePlatform
        currentTopic = thread.supportTopic
        activeOrderCard = thread.activeOrderCard
        initialContextType = thread.contextType
        initialContextID = thread.contextID
        initialOrderID = thread.orderID
        initialSourceScreen = thread.sourceScreen
        initialSourceEntityID = thread.sourceEntityID

        customerName = thread.displayName
        customerAvatarUrl = thread.initialCustomerPhotoURL
    }

    deinit {
        messagesListener?.remove()
        threadListener?.remove()
    }

    var allowsReply: Bool { status.allowsReply }

    var isAssignedToMe: Bool {
        !assignedTo.isEmpty && assignedTo == currentUID
    }

    var isAssignedToOther: Bool {
        !assignedTo.isEmpty && assignedTo != currentUID && assignedTo != SupportContract.officialSupportUserID
    }

    var canSend: Bool {
        canManage
            && allowsReply
            && !isAssignedToOther
            && !isSending
            && !isUploadingMedia
            && !isUpdatingStatus
            && !isAssigning
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var canSendSticker: Bool {
        canManage
            && allowsReply
            && !isAssignedToOther
            && !isSending
            && !isUploadingMedia
            && !isUpdatingStatus
            && !isAssigning
            && !threadID.isEmpty
            && !currentUID.isEmpty
    }

    var canSendMedia: Bool { canSendSticker }

    /// Legacy placeholder precedence, preserved in order.
    var composerPlaceholder: String {
        if !canManage { return supportText("SupportChats_ManageDenied", "الرد يتطلب صلاحية support.manage.") }
        if isAssignedToOther { return supportText("SupportChats_AssignedToOther_Placeholder", "المحادثة مُسنَدة لموظف آخر — استلمها أولاً للرد.") }
        if !allowsReply { return supportText("SupportChats_ReopenToReply", "اضبط الحالة على نشطة قبل الرد.") }
        if isAssigning { return supportText("SupportChats_Assigning", "جارٍ استلام المحادثة…") }
        if isUpdatingStatus { return supportText("SupportChats_StatusUpdating", "جارٍ تحديث حالة المحادثة…") }
        if isUploadingMedia { return supportText("SupportChats_UploadingMedia", "جارٍ رفع الصورة…") }
        if isSending { return supportText("SupportChats_Sending", "جارٍ إرسال الرد…") }
        return supportText("SupportChats_MessagePlaceholder", "الرد على العميل")
    }

    // MARK: Listeners

    func start() {
        listenerGeneration &+= 1
        unreadMessageID = nil
        lastAcknowledgedID = nil
        isMarkingRead = false
        listenThread()
        listenMessages()
        enrichCustomerProfile()
        PPAdminStickerStore.shared.warmStickerCache()
        resolveInitialChatContext()
        if !assignedTo.isEmpty {
            resolveAssignedAgentName(assignedTo)
        }
    }

    func stop() {
        listenerGeneration &+= 1
        messagesGeneration &+= 1
        unreadMessageID = nil
        contextRevision &+= 1
        messagesListener?.remove()
        messagesListener = nil
        threadListener?.remove()
        threadListener = nil
    }

    private func listenThread() {
        guard !threadID.isEmpty else { return }
        threadListener?.remove()

        let uid = currentUID
        let generation = listenerGeneration
        threadListener = Firestore.firestore()
            .collection(SupportContract.chatsCollection)
            .document(threadID)
            .addSnapshotListener { [weak self] snapshot, error in
                guard error == nil, let snapshot, snapshot.exists else { return }
                let data = snapshot.data() ?? [:]
                let projected = SupportThread(
                    data: data,
                    documentID: snapshot.documentID,
                    currentUID: uid
                )
                Task { @MainActor in
                    guard let self, self.listenerGeneration == generation else { return }
                    self.status = projected.status
                    self.lifecycleVersion = projected.lifecycleVersion
                    if self.assignedTo != projected.assignedTo {
                        self.assignedTo = projected.assignedTo
                        if projected.assignedTo.isEmpty {
                            self.assignedAgentName = ""
                        } else if projected.assignedTo == self.currentUID {
                            self.assignedAgentName = Language.isRTL() ? "أنت" : "You"
                        } else if !projected.assignedAgentName.isEmpty {
                            self.assignedAgentName = projected.assignedAgentName
                        } else {
                            self.resolveAssignedAgentName(projected.assignedTo)
                        }
                    } else if !projected.assignedTo.isEmpty && projected.assignedTo != self.currentUID && !projected.assignedAgentName.isEmpty {
                        self.assignedAgentName = projected.assignedAgentName
                    } else if !projected.assignedTo.isEmpty && self.assignedAgentName.isEmpty {
                        self.resolveAssignedAgentName(projected.assignedTo)
                    }
                    if !projected.displayName.isEmpty && (self.customerName.isEmpty || self.customerName == self.threadID.prefix(8) || self.customerName == self.customerID.prefix(8)) {
                        self.customerName = projected.displayName
                        self.title = projected.displayName
                    }
                    self.unreadMessageID = projected.isUnread ? projected.lastMessageID : nil
                    self.markRead()
                    // A missing field on a later customer message clears the prior topic.
                    self.currentTopic = projected.supportTopic
                    self.activeOrderCard = projected.activeOrderCard
                    self.resolveInitialChatContext(threadData: data)
                }
            }
    }

    func listenMessages() {
        guard !threadID.isEmpty else {
            isLoading = false
            return
        }
        messagesListener?.remove()
        messagesGeneration &+= 1
        let generation = messagesGeneration
        isLoading = true
        hasMessagesError = false

        messagesListener = Firestore.firestore()
            .collection(SupportContract.chatsCollection)
            .document(threadID)
            .collection(SupportContract.messagesCollection)
            .order(by: "timestamp", descending: true)
            .limit(to: SupportContract.messageLimit)
            .addSnapshotListener { [weak self] snapshot, error in
                let failed = error != nil
                // Server returns newest-first; display oldest→newest.
                let rawDocs = snapshot?.documents ?? []
                let parsed: [SupportMessage] = rawDocs
                    .reversed()
                    .map { SupportMessage(data: $0.data(), documentID: $0.documentID) }
                Task { @MainActor in
                    guard let self, self.messagesGeneration == generation else { return }
                    self.isLoading = false
                    if failed {
                        self.hasMessagesError = true
                        self.messages = []
                        return
                    }
                    self.hasMessagesError = false
                    self.messages = parsed
                    self.markRead()
                    self.resolveMissingStickerURLs()
                }
            }
    }

    // MARK: Customer & Context Enrichment

    private func enrichCustomerProfile() {
        guard !customerID.isEmpty else { return }
        let cid = customerID
        let db = Firestore.firestore()

        // 1. Fetch PublicUserProfiles for fast resolution
        db.collection("PublicUserProfiles").document(cid).getDocument { [weak self] snapshot, _ in
            guard let self, let data = snapshot?.data(), snapshot?.exists == true else { return }
            let name = supportTrimmed(data["displayName"]).isEmpty ? supportTrimmed(data["name"]) : supportTrimmed(data["displayName"])
            let photo = supportTrimmed(data["photoURL"]).isEmpty ? supportTrimmed(data["userImage"]) : supportTrimmed(data["photoURL"])
            let phone = supportTrimmed(data["phone"]).isEmpty ? supportTrimmed(data["phoneNumber"]) : supportTrimmed(data["phone"])

            Task { @MainActor in
                if !name.isEmpty && (self.customerName.isEmpty || self.customerName == self.threadID.prefix(8) || self.customerName == cid.prefix(8)) {
                    self.customerName = name
                    self.title = name
                }
                if !photo.isEmpty && self.customerAvatarUrl.isEmpty {
                    self.customerAvatarUrl = photo
                }
                if !phone.isEmpty && self.customerPhone.isEmpty {
                    self.customerPhone = phone
                }
            }
        }

        // 2. Fetch UsersCol for full profile, verification, phone, email, join date
        db.collection("UsersCol").document(cid).getDocument { [weak self] snapshot, _ in
            guard let self, let data = snapshot?.data(), snapshot?.exists == true else { return }
            let uName = supportTrimmed(data["UserName"]).isEmpty
                ? (supportTrimmed(data["displayName"]).isEmpty
                   ? (supportTrimmed(data["Name"]).isEmpty ? supportTrimmed(data["name"]) : supportTrimmed(data["Name"]))
                   : supportTrimmed(data["displayName"]))
                : supportTrimmed(data["UserName"])
            let uPhoto = supportTrimmed(data["userImage"]).isEmpty
                ? (supportTrimmed(data["photoURL"]).isEmpty ? supportTrimmed(data["avatarUrl"]) : supportTrimmed(data["photoURL"]))
                : supportTrimmed(data["userImage"])
            let uPhone = supportTrimmed(data["phoneNumber"]).isEmpty ? supportTrimmed(data["phone"]) : supportTrimmed(data["phoneNumber"])
            let uEmail = supportTrimmed(data["email"])
            let verified = (data["isVerified"] as? Bool) ?? (data["verified"] as? Bool) ?? false
            let created = supportDate(data["createdAt"]) ?? supportDate(data["accountCreatedAt"]) ?? supportDate(data["registrationDate"])

            Task { @MainActor in
                if !uName.isEmpty {
                    self.customerName = uName
                    self.title = uName
                }
                if !uPhoto.isEmpty {
                    self.customerAvatarUrl = uPhoto
                }
                if !uPhone.isEmpty {
                    self.customerPhone = uPhone
                }
                if !uEmail.isEmpty {
                    self.customerEmail = uEmail
                }
                self.isCustomerVerified = verified
                if let created {
                    let fmt = DateFormatter()
                    fmt.dateStyle = .medium
                    fmt.locale = Locale(identifier: Language.isRTL() ? "ar" : "en")
                    self.customerJoinDate = fmt.string(from: created)
                }
            }
        }
    }

    func resolveInitialChatContext(threadData: [String: Any]? = nil) {
        contextRevision &+= 1
        let revision = contextRevision
        // A general message on a reused thread supersedes stale entity fields.
        // Do not look up a recent order or pass a customer UID to an order route.
        if let topic = currentTopic {
            let origin = supportText("SupportTopic_Hub", "مركز الدعم")
            chatContext = SupportChatContextDescriptor(
                category: .generalSupport,
                title: topic.title,
                referenceId: "",
                primaryMetric: supportText("SupportTopic_NoOrder", "بدون طلب مرتبط"),
                statusText: status.title,
                statusColor: status.tint,
                originScreen: origin,
                platform: sourcePlatform,
                metadataItems: [
                    SupportContextMetaItem(label: supportText("SupportTopic_Label", "الموضوع"), value: topic.title),
                    SupportContextMetaItem(label: supportText("SupportContext_OriginScreen", "شاشة البدء"), value: origin)
                ],
                rawEntityId: ""
            )
            isLoadingContext = false
            return
        }
        if chatContext?.category == .generalSupport { chatContext = nil }
        isLoadingContext = true
        let db = Firestore.firestore()
        let cid = customerID

        var cType = initialContextType.lowercased()
        var cID = initialContextID
        var ordID = initialOrderID
        var screen = initialSourceScreen
        var platform = sourcePlatform.isEmpty ? "iOS" : sourcePlatform

        if let threadData {
            let tType = supportTrimmed(threadData["contextType"]).lowercased()
            if !tType.isEmpty { cType = tType }
            let tID = supportTrimmed(threadData["contextId"]).isEmpty ? supportTrimmed(threadData["contextID"]) : supportTrimmed(threadData["contextId"])
            if !tID.isEmpty { cID = tID }
            let cardOrd = SupportOrderCard(data: threadData["activeOrderCard"])?.orderId ?? ""
            let tOrd = !cardOrd.isEmpty
                ? cardOrd
                : (supportTrimmed(threadData["orderId"]).isEmpty ? supportTrimmed(threadData["orderNumber"]) : supportTrimmed(threadData["orderId"]))
            if !tOrd.isEmpty { ordID = tOrd }
            let tScreen = supportTrimmed(threadData["sourceScreen"])
            if !tScreen.isEmpty { screen = tScreen }
            let tPlatform = supportTrimmed(threadData["sourcePlatform"])
            if !tPlatform.isEmpty { platform = tPlatform }
        }
        if ordID.isEmpty, let card = activeOrderCard {
            ordID = card.orderId
        }

        // CASE 1: Explicit Order Context
        if !ordID.isEmpty || cType == "order" || cType == "orders" {
            let targetID = !ordID.isEmpty ? ordID : cID
            if let card = activeOrderCard, card.orderId == targetID {
                let statusInfo = card.statusDisplay
                var meta: [SupportContextMetaItem] = [
                    SupportContextMetaItem(label: supportText("SupportContext_OrderNum", "رقم الطلب"), value: "#\(card.orderNumber)"),
                    SupportContextMetaItem(label: supportText("SupportContext_Total", "الإجمالي"), value: card.formattedTotal),
                    SupportContextMetaItem(label: supportText("SupportContext_Status", "حالة الطلب"), value: statusInfo.title),
                    SupportContextMetaItem(label: supportText("SupportContext_ItemsCount", "عدد الأصناف"), value: card.formattedItemCount)
                ]
                if !card.deliveryStatus.isEmpty {
                    meta.append(SupportContextMetaItem(label: supportText("SupportContext_Delivery", "حالة الشحن"), value: card.deliveryStatus))
                }
                chatContext = SupportChatContextDescriptor(
                    category: .order,
                    title: "\(supportText("SupportContext_OrderActive", "طلب شراء")) #\(card.orderNumber)",
                    referenceId: card.orderId,
                    primaryMetric: card.formattedTotal,
                    statusText: statusInfo.title,
                    statusColor: statusInfo.color,
                    originScreen: screen.isEmpty ? supportText("SupportContext_Storefront", "متجر بيور بتس") : screen,
                    platform: "\(platform) App",
                    metadataItems: meta,
                    rawEntityId: card.orderId
                )
            }
            resolveOrderContext(orderID: targetID, screen: screen, platform: platform)
            return
        }

        // CASE 2: Pet Ad / Adoption
        if cType == "pet" || cType == "pet_ad" || cType == "adopt" || cType == "adopt_pets" {
            resolvePetContext(category: cType, petID: cID, screen: screen, platform: platform)
            return
        }

        // CASE 3: Hotel Stay
        if cType == "hotel" || cType == "hotelreservations" || cType == "pets_hotel" {
            resolveHotelContext(reservationID: cID, screen: screen, platform: platform)
            return
        }

        // CASE 4: Specific Non-Generic App Screen Origin
        let genericScreens: Set<String> = ["support_chat", "support", "chat", "account_menu", "general"]
        if !screen.isEmpty && !genericScreens.contains(screen.lowercased()) {
            self.chatContext = SupportChatContextDescriptor(
                category: .appScreen,
                title: String(format: supportText("SupportContext_FromScreen_Format", "استفسار من: %@"), screen),
                referenceId: cID.isEmpty ? cid : cID,
                primaryMetric: supportText("SupportContext_ActiveSession", "جلسة نشطة"),
                statusText: supportText("SupportContext_DirectInquiry", "استفسار مباشر"),
                statusColor: Color(red: 0.88, green: 0.62, blue: 0.22),
                originScreen: screen,
                platform: "\(platform) App",
                metadataItems: [
                    SupportContextMetaItem(label: supportText("SupportContext_OriginScreen", "شاشة البدء"), value: screen),
                    SupportContextMetaItem(label: supportText("SupportContext_Platform", "بيئة التشغيل"), value: "\(platform) App"),
                    SupportContextMetaItem(label: supportText("SupportContext_CustomerID", "معرّف العميل"), value: cid.isEmpty ? "-" : cid)
                ],
                rawEntityId: cID
            )
            self.isLoadingContext = false
            return
        }

        // CASE 5: Proactively check for customer's latest order
        if !cid.isEmpty {
            db.collection("Orders")
                .whereField("userId", isEqualTo: cid)
                .order(by: "createdAt", descending: true)
                .limit(to: 1)
                .getDocuments { [weak self] snap, _ in
                    guard let self, self.contextRevision == revision else { return }
                    if let doc = snap?.documents.first, doc.exists {
                        self.buildOrderDescriptor(docID: doc.documentID, data: doc.data(), isProactiveRecent: true, platform: platform)
                    } else {
                        self.buildCustomerRadarDescriptor(platform: platform)
                    }
                }
        } else {
            buildCustomerRadarDescriptor(platform: platform)
        }
    }

    private func resolveOrderContext(orderID: String, screen: String, platform: String) {
        let db = Firestore.firestore()
        let revision = contextRevision
        db.collection("Orders").document(orderID).getDocument { [weak self] snapshot, _ in
            guard let self, self.contextRevision == revision else { return }
            if let data = snapshot?.data(), snapshot?.exists == true {
                self.buildOrderDescriptor(docID: snapshot?.documentID ?? orderID, data: data, isProactiveRecent: false, platform: platform)
            } else {
                db.collection("Orders").whereField("orderNumber", isEqualTo: orderID).limit(to: 1).getDocuments { [weak self] querySnap, _ in
                    guard let self, self.contextRevision == revision else { return }
                    if let doc = querySnap?.documents.first, doc.exists {
                        self.buildOrderDescriptor(docID: doc.documentID, data: doc.data(), isProactiveRecent: false, platform: platform)
                    } else {
                        let meta = [
                            SupportContextMetaItem(label: supportText("SupportContext_OrderNum", "رقم الطلب"), value: "#\(orderID)"),
                            SupportContextMetaItem(label: supportText("SupportContext_Platform", "المنصة"), value: "\(platform) App")
                        ]
                        self.chatContext = SupportChatContextDescriptor(
                            category: .order,
                            title: "\(supportText("SupportContext_OrderActive", "طلب شراء")) #\(orderID)",
                            referenceId: orderID,
                            primaryMetric: supportText("SupportContext_OrderActive", "طلب شراء"),
                            statusText: supportText("SupportContext_Active", "نشط"),
                            statusColor: Color(red: 0.94, green: 0.44, blue: 0.28),
                            originScreen: screen.isEmpty ? supportText("SupportContext_Storefront", "متجر بيور بتس") : screen,
                            platform: "\(platform) App",
                            metadataItems: meta,
                            rawEntityId: orderID
                        )
                        self.isLoadingContext = false
                    }
                }
            }
        }
    }

    private func resolvePetContext(category: String, petID: String, screen: String, platform: String) {
        let db = Firestore.firestore()
        let col = (category == "adopt" || category == "adopt_pets") ? "adopt_pets" : "pet_ads"
        let isAdopt = (category == "adopt" || category == "adopt_pets")

        let revision = contextRevision
        db.collection(col).document(petID).getDocument { [weak self] snapshot, _ in
            guard let self, self.contextRevision == revision else { return }
            if let data = snapshot?.data(), snapshot?.exists == true {
                let name = supportTrimmed(data["name"]).isEmpty ? supportTrimmed(data["title"]) : supportTrimmed(data["name"])
                let breed = supportTrimmed(data["breed"]).isEmpty ? supportTrimmed(data["kind"]) : supportTrimmed(data["breed"])
                let price = (data["price"] as? NSNumber)?.doubleValue ?? 0.0
                let curr = supportTrimmed(data["currency"]).isEmpty ? "ر.ق" : supportTrimmed(data["currency"])
                let status = supportTrimmed(data["status"])

                let titleText = name.isEmpty ? (isAdopt ? supportText("SupportContext_AdoptionListing", "طلب تبني") : supportText("SupportContext_PetListing", "إعلان حيوان أليف")) : name
                let metric = isAdopt ? supportText("SupportContext_FreeAdoption", "تبني مجاني") : (price > 0 ? String(format: "%.2f %@", price, curr) : "")

                var meta: [SupportContextMetaItem] = [
                    SupportContextMetaItem(label: supportText("SupportContext_PetName", "الاسم"), value: titleText),
                    SupportContextMetaItem(label: supportText("SupportContext_Breed", "السلالة / النوع"), value: breed.isEmpty ? supportText("Unknown", "غير محدد") : breed)
                ]
                if !metric.isEmpty {
                    meta.append(SupportContextMetaItem(label: supportText("SupportContext_Fee", "السعر / المقابل"), value: metric))
                }
                if !status.isEmpty {
                    meta.append(SupportContextMetaItem(label: supportText("SupportContext_Status", "الحالة"), value: status))
                }

                self.chatContext = SupportChatContextDescriptor(
                    category: isAdopt ? .adoption : .petListing,
                    title: titleText,
                    referenceId: petID,
                    primaryMetric: metric.isEmpty ? breed : metric,
                    statusText: status.isEmpty ? supportText("Active", "نشط") : status,
                    statusColor: isAdopt ? Color(red: 0.88, green: 0.35, blue: 0.55) : Color(red: 0.25, green: 0.65, blue: 0.85),
                    originScreen: screen.isEmpty ? (isAdopt ? supportText("SupportContext_Adoptions", "قسم التبني") : supportText("SupportContext_PetMarket", "سوق الحيوانات")) : screen,
                    platform: "\(platform) App",
                    metadataItems: meta,
                    rawEntityId: petID
                )
                self.isLoadingContext = false
            } else {
                self.buildCustomerRadarDescriptor(platform: platform)
            }
        }
    }

    private func resolveHotelContext(reservationID: String, screen: String, platform: String) {
        let db = Firestore.firestore()
        let revision = contextRevision
        db.collection("hotelReservations").document(reservationID).getDocument { [weak self] snapshot, _ in
            guard let self, self.contextRevision == revision else { return }
            if let data = snapshot?.data(), snapshot?.exists == true {
                let suite = supportTrimmed(data["suiteName"]).isEmpty ? supportTrimmed(data["roomName"]) : supportTrimmed(data["suiteName"])
                let petName = supportTrimmed(data["petName"])
                let checkIn = supportDate(data["checkInDate"])
                let checkOut = supportDate(data["checkOutDate"])
                let status = supportTrimmed(data["status"])

                let titleText = suite.isEmpty ? supportText("SupportContext_HotelBooking", "حجز فندق الحيوانات") : suite
                var datesStr = ""
                if let checkIn {
                    let fmt = DateFormatter()
                    fmt.dateFormat = "d MMM"
                    fmt.locale = Locale(identifier: Language.isRTL() ? "ar" : "en")
                    datesStr = fmt.string(from: checkIn)
                    if let checkOut {
                        datesStr += " - \(fmt.string(from: checkOut))"
                    }
                }

                var meta: [SupportContextMetaItem] = [
                    SupportContextMetaItem(label: supportText("SupportContext_Suite", "الجناح"), value: titleText)
                ]
                if !petName.isEmpty {
                    meta.append(SupportContextMetaItem(label: supportText("SupportContext_PetGuest", "النزيل"), value: petName))
                }
                if !datesStr.isEmpty {
                    meta.append(SupportContextMetaItem(label: supportText("SupportContext_StayDates", "فترة الإقامة"), value: datesStr))
                }

                self.chatContext = SupportChatContextDescriptor(
                    category: .hotelStay,
                    title: titleText,
                    referenceId: reservationID,
                    primaryMetric: datesStr.isEmpty ? petName : datesStr,
                    statusText: status.isEmpty ? supportText("Active", "مؤكد") : status,
                    statusColor: Color(red: 0.60, green: 0.45, blue: 0.88),
                    originScreen: screen.isEmpty ? supportText("SupportContext_HotelSection", "فندق بيور بتس") : screen,
                    platform: "\(platform) App",
                    metadataItems: meta,
                    rawEntityId: reservationID
                )
                self.isLoadingContext = false
            } else {
                self.buildCustomerRadarDescriptor(platform: platform)
            }
        }
    }

    private func buildOrderDescriptor(docID: String, data: [String: Any], isProactiveRecent: Bool, platform: String) {
        let ordNum = supportTrimmed(data["orderNumber"]).isEmpty ? docID : supportTrimmed(data["orderNumber"])
        let total = (data["totalAmount"] as? NSNumber)?.doubleValue ?? 0.0
        let curr = supportTrimmed(data["currency"]).isEmpty ? "ر.ق" : supportTrimmed(data["currency"])
        let rawStatus = supportTrimmed(data["status"]).isEmpty ? supportTrimmed(data["rawStatus"]) : supportTrimmed(data["status"])
        let deliveryStatus = supportTrimmed(data["deliveryStatus"])
        let itemsCount = (data["items"] as? [Any])?.count ?? (data["itemCount"] as? NSNumber)?.intValue ?? 1

        let statusTitle: String
        let statusColor: Color
        switch rawStatus.lowercased() {
        case "pending", "awaiting_payment":
            statusTitle = supportText("OrderStatus_Pending", "بانتظار الدفع")
            statusColor = Color(red: 0.88, green: 0.62, blue: 0.22)
        case "processing", "preparing":
            statusTitle = supportText("OrderStatus_Processing", "قيد التجهيز")
            statusColor = Color(red: 0.25, green: 0.65, blue: 0.85)
        case "ready", "ready_for_pickup":
            statusTitle = supportText("OrderStatus_Ready", "جاهز للتسليم")
            statusColor = Color(red: 0.30, green: 0.75, blue: 0.65)
        case "in_transit", "shipped", "out_for_delivery":
            statusTitle = supportText("OrderStatus_InTransit", "في الطريق إلى العميل")
            statusColor = Color(uiColor: .ppPrimary)
        case "completed", "delivered":
            statusTitle = supportText("OrderStatus_Delivered", "تم التوصيل بنجاح")
            statusColor = Color(uiColor: .ppSuccess)
        case "cancelled", "rejected":
            statusTitle = supportText("OrderStatus_Cancelled", "ملغي")
            statusColor = Color(uiColor: .ppError)
        default:
            statusTitle = rawStatus.isEmpty ? supportText("OrderStatus_Active", "طلب نشط") : rawStatus
            statusColor = Color(uiColor: .ppPrimary)
        }

        let prefix = isProactiveRecent
            ? supportText("SupportContext_OrderRecent", "آخر طلب للعميل")
            : supportText("SupportContext_OrderActive", "طلب شراء")

        var meta: [SupportContextMetaItem] = [
            SupportContextMetaItem(label: supportText("SupportContext_OrderNum", "رقم الطلب"), value: "#\(ordNum)"),
            SupportContextMetaItem(label: supportText("SupportContext_Total", "الإجمالي"), value: String(format: "%.2f %@", total, curr)),
            SupportContextMetaItem(label: supportText("SupportContext_Status", "حالة الطلب"), value: statusTitle),
            SupportContextMetaItem(label: supportText("SupportContext_ItemsCount", "عدد الأصناف"), value: "\(itemsCount)")
        ]
        if !deliveryStatus.isEmpty {
            meta.append(SupportContextMetaItem(label: supportText("SupportContext_Delivery", "حالة الشحن"), value: deliveryStatus))
        }

        self.chatContext = SupportChatContextDescriptor(
            category: .order,
            title: "\(prefix) #\(ordNum)",
            referenceId: docID,
            primaryMetric: String(format: "%.2f %@", total, curr),
            statusText: statusTitle,
            statusColor: statusColor,
            originScreen: supportText("SupportContext_Storefront", "متجر بيور بتس"),
            platform: "\(platform) App",
            metadataItems: meta,
            rawEntityId: docID
        )
        self.isLoadingContext = false
    }

    private func buildCustomerRadarDescriptor(platform: String) {
        let titleText = String(format: supportText("SupportContext_GeneralSupport_Format", "محادثة دعم مباشرة • %@"), "\(platform) App")
        var meta: [SupportContextMetaItem] = [
            SupportContextMetaItem(label: supportText("SupportContext_Customer", "العميل"), value: customerName.isEmpty ? customerID : customerName),
            SupportContextMetaItem(label: supportText("SupportContext_Platform", "المنصة"), value: "\(platform) App")
        ]
        if !customerPhone.isEmpty {
            meta.append(SupportContextMetaItem(label: supportText("SupportContext_Phone", "رقم الجوال"), value: customerPhone))
        }
        if !customerJoinDate.isEmpty {
            meta.append(SupportContextMetaItem(label: supportText("SupportContext_MemberSince", "عضو منذ"), value: customerJoinDate))
        }

        self.chatContext = SupportChatContextDescriptor(
            category: .customerIntelligence,
            title: titleText,
            referenceId: customerID,
            primaryMetric: isCustomerVerified ? supportText("SupportContext_Verified", "عميل موثق") : supportText("SupportContext_Registered", "عميل مسجل"),
            statusText: supportText("SupportContext_LiveChat", "دعم مباشر"),
            statusColor: Color(uiColor: .ppSuccess),
            originScreen: supportText("SupportContext_AppHome", "التطبيق الرئيسي"),
            platform: "\(platform) App",
            metadataItems: meta,
            rawEntityId: customerID
        )
        self.isLoadingContext = false
    }

    // MARK: Mutations

    private func markRead() {
        // Thread and message snapshots arrive independently. Wait for both before acknowledging.
        guard canManage, !isMarkingRead, !threadID.isEmpty, !currentUID.isEmpty,
              Auth.auth().currentUser?.uid == currentUID,
              threadListener != nil, messagesListener != nil, !isLoading, !hasMessagesError,
              let expected = unreadMessageID, let newest = messages.last, !newest.isOfficial,
              expected.isEmpty || expected == newest.id, newest.id != lastAcknowledgedID else { return }
        isMarkingRead = true
        let generation = listenerGeneration
        let messageID = newest.id
        SupportCommand.invoke(payload: [
            "action": "mark_read",
            "threadId": threadID,
            "expectedLastMessageId": expected
        ]) { [weak self] response in
            Task { @MainActor in
                guard let self, self.listenerGeneration == generation else { return }
                self.isMarkingRead = false
                if let response, !response.isStale { self.lastAcknowledgedID = messageID }
                // A newer snapshot may have arrived while the callable was in flight.
                // Recheck once for a changed target, never loop on the same failed request.
                if self.messages.last?.id != messageID || self.unreadMessageID != expected {
                    self.markRead()
                }
            }
        }
    }

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canManage, allowsReply, !isSending, !isUpdatingStatus,
              !text.isEmpty, !threadID.isEmpty, !currentUID.isEmpty else { return }

        // Reuse the pending command ID when retrying identical text.
        let retrying = !pendingMessageID.isEmpty && pendingMessageText == text
        if !retrying {
            pendingMessageID = UUID().uuidString
            pendingMessageText = text
        }

        isSending = true
        draft = ""

        SupportCommand.invokeDetailed(payload: [
            "action": "send_staff_reply",
            "threadId": threadID,
            "messageId": pendingMessageID,
            "expectedVersion": lifecycleVersion,
            "sourceApp": SupportContract.sourceApp,
            "sourcePlatform": SupportContract.sourcePlatform,
            "message": ["text": text, "type": 0]
        ]) { [weak self] outcome in
            Task { @MainActor in
                guard let self else { return }
                self.isSending = false
                switch outcome {
                case .failure(let failure):
                    // Restore the text and keep the command ID for an idempotent retry.
                    self.draft = text
                    if failure.isAssignedToOther {
                        if !failure.assignedTo.isEmpty {
                            self.assignedTo = failure.assignedTo
                            self.resolveAssignedAgentName(failure.assignedTo)
                        }
                        self.alertMessage = supportText(
                            "SupportChats_AssignedCollision_Alert",
                            "هذه المحادثة مُسنَدة حالياً لموظف آخر. اضغط \"استلام المحادثة\" في الأعلى لتولي الرد."
                        )
                    } else {
                        self.alertMessage = failure.message.isEmpty
                            ? supportText("SupportChats_ReplyError", "تعذر إرسال رد الدعم.")
                            : failure.message
                    }
                case .success(let response):
                    self.pendingMessageID = ""
                    self.pendingMessageText = ""
                    self.status = SupportStatus(raw: response.supportStatus ?? "active")
                    if let version = response.lifecycleVersion { self.lifecycleVersion = version }
                }
            }
        }
    }

    func claimOrTakeOver() {
        guard canManage, allowsReply, !isAssigning, !isUpdatingStatus, !isSending,
              !threadID.isEmpty, !currentUID.isEmpty else { return }
        isAssigning = true
        SupportCommand.invokeDetailed(payload: [
            "action": "assign",
            "threadId": threadID,
            "assigneeUid": currentUID,
            "expectedVersion": lifecycleVersion
        ]) { [weak self] outcome in
            Task { @MainActor in
                guard let self else { return }
                self.isAssigning = false
                switch outcome {
                case .failure(let failure):
                    self.alertMessage = failure.message.isEmpty
                        ? supportText("SupportChats_AssignError", "تعذر استلام المحادثة.")
                        : failure.message
                case .success(let response):
                    self.assignedTo = response.assignedTo ?? self.currentUID
                    self.resolveAssignedAgentName(self.assignedTo)
                    if self.status == .waiting { self.status = .active }
                    if let version = response.lifecycleVersion { self.lifecycleVersion = version }
                }
            }
        }
    }

    private func resolveAssignedAgentName(_ uid: String) {
        let clean = uid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != SupportContract.officialSupportUserID else {
            assignedAgentName = ""
            return
        }
        if clean == currentUID {
            assignedAgentName = Language.isRTL() ? "أنت" : "You"
            return
        }
        Firestore.firestore().collection("staff_users").document(clean).getDocument { [weak self] snap, _ in
            let data = snap?.data() ?? [:]
            let resolved = [
                supportTrimmed(data["displayName"]),
                supportTrimmed(data["name"]),
                supportTrimmed(data["fullName"]),
                supportTrimmed(data["email"])
            ].first(where: { !$0.isEmpty }) ?? String(clean.prefix(8))
            Task { @MainActor in
                guard let self, self.assignedTo == clean else { return }
                self.assignedAgentName = resolved
            }
        }
    }

    private func resolveMissingStickerURLs() {
        for message in messages where message.isSticker && message.fileURL == nil {
            guard let path = message.stickerStoragePath else { continue }
            let messageID = message.id
            PPAdminStickerStore.shared.resolveURL(for: path) { [weak self] (url: URL?) in
                guard let url else { return }
                Task { @MainActor [weak self] in
                    // A late URL must never restore a withdrawn or replaced sticker.
                    guard let self, self.messagesListener != nil,
                          let index = self.messages.firstIndex(where: { $0.id == messageID }),
                          self.messages[index].isSticker,
                          self.messages[index].stickerStoragePath == path,
                          self.messages[index].fileURL == nil else { return }
                    self.messages[index].fileURL = url.absoluteString
                }
            }
        }
    }

    func sendSticker(_ sticker: PPChatSticker) {
        guard canManage, allowsReply, !isSending, !isUpdatingStatus,
              !threadID.isEmpty, !currentUID.isEmpty else { return }

        let downloadURL = sticker.downloadURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        let storagePath = sticker.storagePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !downloadURL.isEmpty, !storagePath.isEmpty else { return }

        let stickerMessageID = UUID().uuidString
        let stickerText = sticker.displayName.isEmpty ? "🐾" : sticker.displayName

        isSending = true

        SupportCommand.invoke(payload: [
            "action": "send_staff_reply",
            "threadId": threadID,
            "messageId": stickerMessageID,
            "expectedVersion": lifecycleVersion,
            "sourceApp": SupportContract.sourceApp,
            "sourcePlatform": SupportContract.sourcePlatform,
            "message": [
                "text": stickerText,
                "type": 10,
                "kind": "sticker",
                "fileURL": downloadURL,
                "stickerStoragePath": storagePath
            ]
        ]) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.isSending = false
                guard let response = result else {
                    self.alertMessage = supportText("SupportChats_StickerError", "تعذر إرسال الملصق.")
                    return
                }
                self.status = SupportStatus(raw: response.supportStatus ?? "active")
                if let version = response.lifecycleVersion { self.lifecycleVersion = version }
            }
        }
    }

    func sendImageReply(_ image: UIImage, caption: String = "") {
        guard canSendMedia else { return }
        guard let authUID = Auth.auth().currentUser?.uid, !authUID.isEmpty else {
            alertMessage = supportText("SupportChats_UploadMediaError", "تعذر رفع الصورة. حاول مرة أخرى.")
            return
        }

        let cleanCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let messageID = UUID().uuidString
        let targetThreadID = threadID
        let expectedVer = lifecycleVersion

        isUploadingMedia = true
        mediaUploadProgress = 0.05

        let prepared = Self.prepareUploadJPEG(from: image)
        guard let jpegData = prepared.data, !jpegData.isEmpty else {
            isUploadingMedia = false
            mediaUploadProgress = 0
            alertMessage = supportText("SupportChats_UploadMediaError", "تعذر رفع الصورة. حاول مرة أخرى.")
            return
        }

        let storagePath = "Chats/\(targetThreadID)/media/images/\(messageID).jpg"
        let storageRef = Storage.storage()
            .reference()
            .child(storagePath)
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        metadata.customMetadata = [
            "uploaded_by": authUID,
            "thread_id": targetThreadID,
            "message_id": messageID,
            "media_type": "image"
        ]

        let uploadTask = storageRef.putData(jpegData, metadata: metadata) { [weak self] _, uploadError in
            if let uploadError {
                Task { @MainActor in
                    guard let self else { return }
                    self.isUploadingMedia = false
                    self.mediaUploadProgress = 0
                    self.alertMessage = uploadError.localizedDescription.isEmpty
                        ? supportText("SupportChats_UploadMediaError", "تعذر رفع الصورة. حاول مرة أخرى.")
                        : uploadError.localizedDescription
                }
                return
            }

            storageRef.downloadURL { [weak self] url, urlError in
                guard let downloadURL = url, urlError == nil else {
                    storageRef.delete { _ in }
                    Task { @MainActor in
                        guard let self else { return }
                        self.isUploadingMedia = false
                        self.mediaUploadProgress = 0
                        self.alertMessage = urlError?.localizedDescription
                            ?? supportText("SupportChats_UploadMediaError", "تعذر رفع الصورة. حاول مرة أخرى.")
                    }
                    return
                }

                let payload: [String: Any] = [
                    "action": "send_staff_reply",
                    "threadId": targetThreadID,
                    "messageId": messageID,
                    "expectedVersion": expectedVer,
                    "sourceApp": SupportContract.sourceApp,
                    "sourcePlatform": SupportContract.sourcePlatform,
                    "message": [
                        "text": cleanCaption,
                        "type": 1,
                        "fileURL": downloadURL.absoluteString,
                        "mediaThreadId": targetThreadID,
                        "mimeType": "image/jpeg",
                        "fileSize": jpegData.count,
                        "mediaWidth": Int(prepared.pixelWidth),
                        "mediaHeight": Int(prepared.pixelHeight)
                    ]
                ]

                SupportCommand.invokeDetailed(payload: payload) { [weak self] outcome in
                    Task { @MainActor in
                        guard let self else { return }
                        self.isUploadingMedia = false
                        self.mediaUploadProgress = 0
                        switch outcome {
                        case .failure(let failure):
                            // Only remove the uploaded object if the server confirms the message was not committed.
                            Firestore.firestore()
                                .collection(SupportContract.chatsCollection)
                                .document(targetThreadID)
                                .collection(SupportContract.messagesCollection)
                                .document(messageID)
                                .getDocument(source: .server) { snapshot, readError in
                                    if readError == nil, snapshot?.exists == false {
                                        Storage.storage().reference().child(storagePath).delete { _ in }
                                    }
                                }
                            if failure.isAssignedToOther {
                                if !failure.assignedTo.isEmpty {
                                    self.assignedTo = failure.assignedTo
                                    self.resolveAssignedAgentName(failure.assignedTo)
                                }
                                self.alertMessage = supportText(
                                    "SupportChats_AssignedCollision_Alert",
                                    "هذه المحادثة مُسنَدة حالياً لموظف آخر. اضغط \"استلام المحادثة\" في الأعلى لتولي الرد."
                                )
                            } else {
                                self.alertMessage = failure.message.isEmpty
                                    ? supportText("SupportChats_UploadMediaError", "تعذر رفع الصورة. حاول مرة أخرى.")
                                    : failure.message
                            }
                        case .success(let response):
                            self.status = SupportStatus(raw: response.supportStatus ?? "active")
                            if let version = response.lifecycleVersion { self.lifecycleVersion = version }
                        }
                    }
                }
            }
        }

        uploadTask.observe(.progress) { [weak self] snapshot in
            guard let progress = snapshot.progress, progress.totalUnitCount > 0 else { return }
            let fraction = min(1.0, max(0.05, Double(progress.completedUnitCount) / Double(progress.totalUnitCount)))
            Task { @MainActor in
                self?.mediaUploadProgress = fraction
            }
        }
    }

    private static func prepareUploadJPEG(from image: UIImage) -> (data: Data?, pixelWidth: CGFloat, pixelHeight: CGFloat) {
        let maxDimension: CGFloat = 1600
        let rawWidth = image.size.width * image.scale
        let rawHeight = image.size.height * image.scale
        let longest = max(rawWidth, rawHeight)
        let targetImage: UIImage
        if longest > maxDimension, longest > 0 {
            let ratio = maxDimension / longest
            let targetSize = CGSize(width: floor(rawWidth * ratio), height: floor(rawHeight * ratio))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
            targetImage = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
        } else {
            targetImage = image
        }
        let width = targetImage.size.width * targetImage.scale
        let height = targetImage.size.height * targetImage.scale
        return (targetImage.jpegData(compressionQuality: 0.82), width, height)
    }

    func sendOrderCardReply(orderID: String, note: String = "") {
        let safeOrderID = orderID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSendMedia, !safeOrderID.isEmpty else { return }

        let messageID = UUID().uuidString
        isSending = true

        SupportCommand.invokeDetailed(payload: [
            "action": "send_staff_reply",
            "threadId": threadID,
            "messageId": messageID,
            "expectedVersion": lifecycleVersion,
            "sourceApp": SupportContract.sourceApp,
            "sourcePlatform": SupportContract.sourcePlatform,
            "message": [
                "text": note.trimmingCharacters(in: .whitespacesAndNewlines),
                "type": 0,
                "attachedOrderId": safeOrderID
            ]
        ]) { [weak self] outcome in
            Task { @MainActor in
                guard let self else { return }
                self.isSending = false
                switch outcome {
                case .failure(let failure):
                    if failure.isAssignedToOther {
                        if !failure.assignedTo.isEmpty {
                            self.assignedTo = failure.assignedTo
                            self.resolveAssignedAgentName(failure.assignedTo)
                        }
                        self.alertMessage = supportText(
                            "SupportChats_AssignedCollision_Alert",
                            "هذه المحادثة مُسنَدة حالياً لموظف آخر. اضغط \"استلام المحادثة\" في الأعلى لتولي الرد."
                        )
                    } else {
                        self.alertMessage = failure.message.isEmpty
                            ? supportText("SupportChats_OrderCardSendError", "تعذر إرسال بطاقة الطلب.")
                            : failure.message
                    }
                case .success(let response):
                    self.status = SupportStatus(raw: response.supportStatus ?? "active")
                    if let version = response.lifecycleVersion { self.lifecycleVersion = version }
                }
            }
        }
    }

    func transition(to next: SupportStatus) {
        guard canManage, !isUpdatingStatus, !isSending, next != status,
              status.canTransition(to: next),
              !threadID.isEmpty, !currentUID.isEmpty else { return }

        isUpdatingStatus = true
        SupportCommand.invoke(payload: [
            "action": "transition",
            "threadId": threadID,
            "toStatus": next.wireValue,
            "expectedVersion": lifecycleVersion,
            "reason": SupportContract.transitionReason
        ]) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                self.isUpdatingStatus = false
                guard let response = result else {
                    self.alertMessage = supportText("SupportChats_StatusError", "تعذر تحديث حالة المحادثة.")
                    return
                }
                self.status = next
                if let version = response.lifecycleVersion { self.lifecycleVersion = version }
            }
        }
    }
}

// MARK: - Redesigned Top Bar (Customer Name & Luxury Avatar)

private struct SupportThreadTopBar: View {
    @ObservedObject var viewModel: AdminSupportThreadViewModel
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            // 1. Sovereign Circular Back Button
            AdminSquircleBackButton(action: onBack)

            // 2. Customer Avatar & Name Group (Interactive Dossier Trigger)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                viewModel.isShowingCustomerDossier = true
            } label: {
                HStack(spacing: 10) {
                    // Avatar with Presence Dot
                    ZStack(alignment: .bottomTrailing) {
                        AdminRemoteImage(
                            urlString: viewModel.customerAvatarUrl,
                            contentMode: .fill,
                            targetSize: CGSize(width: 42, height: 42),
                            loading: { PPPeekabooAvatar(name: viewModel.customerName.isEmpty ? viewModel.title : viewModel.customerName) }
                        ) {
                            customerMonogram
                        }
                        .frame(width: 42, height: 42)
                        .clipShape(Circle())

                        // Active Presence Ring Dot
                        Circle()
                            .fill(Color(uiColor: .ppSuccess))
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color(uiColor: .ppSurface), lineWidth: 2))
                            .offset(x: 2, y: 2)
                    }

                    // Name & Identity Column
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(viewModel.customerName.isEmpty ? viewModel.title : viewModel.customerName)
                                .font(AdminType.headline)
                                .foregroundColor(AdminSurface.primaryText)
                                .lineLimit(1)

                            if viewModel.isCustomerVerified {
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(Color(uiColor: .ppInfo))
                            }
                        }

                        HStack(spacing: 5) {
                            Circle()
                                .fill(Color(uiColor: .ppSuccess))
                                .frame(width: 6, height: 6)

                            if !viewModel.customerPhone.isEmpty {
                                Text(viewModel.customerPhone)
                                    .font(AdminType.caption2)
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .lineLimit(1)
                            } else {
                                Text(viewModel.canManage
                                     ? supportText("SupportChats_SupportReady", "صلاحية الرد الرسمي مفعّلة")
                                     : supportText("SupportChats_ReadOnly", "عرض فقط"))
                                    .font(AdminType.caption2)
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(viewModel.customerName)
            .accessibilityHint(supportText("SupportChats_ViewCustomerHint", "انقر لعرض ملف العميل."))

            Spacer(minLength: 4)

            // 3. Trailing Status Capsule Dropdown Menu
            statusMenu
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background(AdminSurface.surface.opacity(0.85).background(.ultraThinMaterial))
    }

    private var customerMonogram: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(uiColor: .ppPrimary).opacity(0.85),
                            Color(red: 0.94, green: 0.44, blue: 0.28)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 42, height: 42)

            Text(monogramLetters)
                .font(AdminType.subheadlineBold)
                .foregroundColor(.white)
        }
    }

    private var monogramLetters: String {
        let name = viewModel.customerName.isEmpty ? viewModel.title : viewModel.customerName
        let parts = name.split(separator: " ")
        if parts.count >= 2, let first = parts.first?.first, let second = parts[1].first {
            return "\(first)\(second)"
        } else if let first = name.first {
            return String(first)
        }
        return "P"
    }

    private var statusMenu: some View {
        Menu {
            ForEach(SupportStatus.selectable, id: \.self) { candidate in
                Button {
                    viewModel.transition(to: candidate)
                } label: {
                    if candidate == viewModel.status {
                        Label(candidate.title, systemImage: "checkmark")
                    } else {
                        Text(candidate.title)
                    }
                }
                .disabled(!viewModel.status.canTransition(to: candidate) || candidate == viewModel.status)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: viewModel.status.symbol)
                    .font(.system(size: 11, weight: .bold))
                Text(viewModel.status.title)
                    .font(AdminType.caption2Bold)
                    .lineLimit(1)
                if viewModel.canManage {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
            }
            .foregroundColor(viewModel.status.tint)
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .background(viewModel.status.tint.opacity(0.12), in: Capsule())
            .overlay(Capsule().stroke(viewModel.status.tint.opacity(0.35)))
        }
        .disabled(!viewModel.canManage || viewModel.isUpdatingStatus || viewModel.isSending)
        .accessibilityLabel(supportText("SupportChats_StatusSelector", "حالة المحادثة"))
        .accessibilityValue(viewModel.status.title)
        .accessibilityHint(viewModel.canManage
                           ? supportText("SupportChats_StatusSelectorHint", "اختر حالة الدعم التالية.")
                           : supportText("SupportChats_ReadOnly", "عرض فقط"))
    }
}

// MARK: - Assignment & Collision Control Strip

private struct SupportAssignmentControlStrip: View {
    @ObservedObject var viewModel: AdminSupportThreadViewModel

    var body: some View {
        HStack(spacing: 10) {
            if viewModel.isAssignedToOther {
                Image(systemName: "person.badge.shield.checkmark.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(AdminSurface.amber)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Language.isRTL()
                         ? "مُسنَدة إلى \(viewModel.assignedAgentName.isEmpty ? String(viewModel.assignedTo.prefix(8)) : viewModel.assignedAgentName)"
                         : "Assigned to \(viewModel.assignedAgentName.isEmpty ? String(viewModel.assignedTo.prefix(8)) : viewModel.assignedAgentName)")
                        .font(AdminType.captionBold)
                        .foregroundColor(AdminSurface.primaryText)
                        .lineLimit(1)
                    Text(Language.isRTL() ? "استلم المحادثة لتتمكن من الرد" : "Take over this thread to reply")
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Button {
                    viewModel.claimOrTakeOver()
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.isAssigning {
                            ProgressView().scaleEffect(0.75).tint(.white)
                        } else {
                            Image(systemName: "hand.raised.fill")
                                .font(.system(size: 11, weight: .bold))
                        }
                        Text(Language.isRTL() ? "استلام المحادثة" : "Take Over")
                            .font(AdminType.caption2Bold)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(AdminSurface.amber, in: Capsule())
                }
                .disabled(viewModel.isAssigning || viewModel.isUpdatingStatus || viewModel.isSending)
            } else if viewModel.isAssignedToMe {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(AdminSurface.emerald)
                Text(Language.isRTL() ? "مُسنَدة لك" : "Assigned to you")
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.primaryText)
                Spacer(minLength: 6)
                if viewModel.status == .active {
                    Button {
                        viewModel.transition(to: .waiting)
                    } label: {
                        Text(Language.isRTL() ? "إعادة للانتظار" : "Release")
                            .font(AdminType.caption2Bold)
                            .foregroundColor(AdminSurface.secondaryText)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 28)
                            .background(AdminSurface.control, in: Capsule())
                    }
                    .disabled(viewModel.isUpdatingStatus || viewModel.isSending || viewModel.isAssigning)
                }
            } else {
                Image(systemName: "tray.full.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(AdminSurface.primary)
                Text(Language.isRTL() ? "غير مُسنَدة لموظف" : "Unassigned conversation")
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.secondaryText)
                Spacer(minLength: 6)
                Button {
                    viewModel.claimOrTakeOver()
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.isAssigning {
                            ProgressView().scaleEffect(0.75).tint(.white)
                        } else {
                            Image(systemName: "person.badge.plus")
                                .font(.system(size: 11, weight: .bold))
                        }
                        Text(Language.isRTL() ? "استلام" : "Claim")
                            .font(AdminType.caption2Bold)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 30)
                    .background(AdminSurface.primary, in: Capsule())
                }
                .disabled(viewModel.isAssigning || viewModel.isUpdatingStatus || viewModel.isSending)
            }
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, 8)
        .background(
            viewModel.isAssignedToOther
                ? AdminSurface.amber.opacity(0.12)
                : AdminSurface.surface.opacity(0.7)
        )
    }
}

// MARK: - Reimagined Chat Context Flight Deck (HUD)

private struct SupportChatContextFlightDeck: View {
    @ObservedObject var viewModel: AdminSupportThreadViewModel
    @State private var copiedNotice = false

    var body: some View {
        if let context = viewModel.chatContext {
            VStack(spacing: 0) {
                // Docked Compact Strip
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                        viewModel.isContextExpanded.toggle()
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    HStack(spacing: 10) {
                        // Category Icon Badge with Ambient Breathing Glow
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(context.category.accentColor.opacity(0.14))
                                .frame(width: 34, height: 34)
                            Image(systemName: context.category.iconName)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(context.category.accentColor)
                        }

                        // Summary Text Block
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(context.title)
                                    .font(AdminType.captionBold)
                                    .foregroundColor(AdminSurface.primaryText)
                                    .lineLimit(1)

                                Text(context.category.localizedCategoryName)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(context.category.accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(context.category.accentColor.opacity(0.12), in: Capsule())
                            }

                            HStack(spacing: 5) {
                                Text(context.primaryMetric)
                                    .font(AdminType.caption2Bold)
                                    .foregroundColor(context.category.accentColor)

                                Text("•")
                                    .font(AdminType.caption2)
                                    .foregroundColor(AdminSurface.secondaryText.opacity(0.5))

                                Text(context.statusText)
                                    .font(AdminType.caption2)
                                    .foregroundColor(context.statusColor)

                                if !context.platform.isEmpty {
                                    Text("•")
                                        .font(AdminType.caption2)
                                        .foregroundColor(AdminSurface.secondaryText.opacity(0.5))
                                    Text(context.platform)
                                        .font(AdminType.caption2)
                                        .foregroundColor(AdminSurface.secondaryText)
                                }
                            }
                        }

                        Spacer(minLength: 4)

                        // Expand Chevron Indicator
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(AdminSurface.secondaryText)
                            .rotationEffect(.degrees(viewModel.isContextExpanded ? 180 : 0))
                            .frame(width: 24, height: 24)
                            .background(AdminSurface.hairline.opacity(0.4), in: Circle())
                    }
                    .padding(.horizontal, AdminSpacing.md)
                    .padding(.vertical, 7)
                }
                .buttonStyle(PlainButtonStyle())

                // Expanded Spatial Dossier Content
                if viewModel.isContextExpanded {
                    VStack(spacing: 12) {
                        Divider().background(AdminSurface.hairline)

                        // 2x2 Matrix of Key Data
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(context.metadataItems) { item in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.label)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(AdminSurface.secondaryText)
                                    Text(item.value)
                                        .font(AdminType.captionBold)
                                        .foregroundColor(AdminSurface.primaryText)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(AdminSurface.surface.opacity(0.7), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(AdminSurface.hairline))
                            }
                        }

                        // Action Toolbar
                        HStack(spacing: 8) {
                            if !context.referenceId.isEmpty {
                                // Copy Reference Button
                                Button {
                                    UIPasteboard.general.string = context.referenceId
                                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                                    withAnimation { copiedNotice = true }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                        withAnimation { copiedNotice = false }
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: copiedNotice ? "checkmark" : "doc.on.doc")
                                            .font(.system(size: 11, weight: .bold))
                                        Text(copiedNotice ? supportText("Copied", "تم النسخ ✓") : supportText("SupportContext_CopyRef", "نسخ المرجع"))
                                            .font(AdminType.caption2Bold)
                                    }
                                    .foregroundColor(copiedNotice ? Color(uiColor: .ppSuccess) : AdminSurface.primaryText)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(AdminSurface.surface, in: Capsule())
                                    .overlay(Capsule().stroke(copiedNotice ? Color(uiColor: .ppSuccess) : AdminSurface.hairline))
                                }
                            }

                            // Customer Call Button (if phone available)
                            if !viewModel.customerPhone.isEmpty {
                                Button {
                                    if let url = URL(string: "tel:\(viewModel.customerPhone)"), UIApplication.shared.canOpenURL(url) {
                                        UIApplication.shared.open(url)
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "phone.fill")
                                            .font(.system(size: 11, weight: .bold))
                                        Text(supportText("SupportContext_CallCustomer", "اتصال"))
                                            .font(AdminType.caption2Bold)
                                    }
                                    .foregroundColor(Color(uiColor: .ppSuccess))
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(Color(uiColor: .ppSuccess).opacity(0.12), in: Capsule())
                                    .overlay(Capsule().stroke(Color(uiColor: .ppSuccess).opacity(0.3)))
                                }
                            }

                            Spacer()

                            // Open Full Order Dossier + 1-tap Send Order Card when order context is attached
                            if context.category == .order, !context.rawEntityId.isEmpty {
                                if viewModel.canSendMedia {
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        viewModel.sendOrderCardReply(orderID: context.rawEntityId)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "rectangle.stack.badge.plus")
                                                .font(.system(size: 11, weight: .bold))
                                            Text(supportText("SupportChats_SendOrderCardShort", "إرسال البطاقة"))
                                                .font(AdminType.caption2Bold)
                                        }
                                        .foregroundColor(AdminSurface.primary)
                                        .padding(.horizontal, 10)
                                        .frame(height: 32)
                                        .background(AdminSurface.primary.opacity(0.12), in: Capsule())
                                        .overlay(Capsule().stroke(AdminSurface.primary.opacity(0.3)))
                                    }
                                    .disabled(!viewModel.canSendMedia)
                                }

                                Button {
                                    NotificationCenter.default.post(
                                        name: .PPAdminRouteToPaymentOrder,
                                        object: nil,
                                        userInfo: [PPAdminRouteToPaymentOrderIDUserInfoKey: context.rawEntityId]
                                    )
                                } label: {
                                    HStack(spacing: 4) {
                                        Image(systemName: "bag.fill")
                                            .font(.system(size: 11, weight: .bold))
                                        Text(supportText("SupportChats_OrderCardOpen", "فتح الطلب"))
                                            .font(AdminType.caption2Bold)
                                    }
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(AdminSurface.primary, in: Capsule())
                                }
                            }

                            // Full Preview Sheet Trigger
                            Button {
                                viewModel.isShowingContextDetail = true
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.system(size: 11, weight: .bold))
                                    Text(supportText("SupportContext_ViewFull", "معاينة كاملة"))
                                        .font(AdminType.caption2Bold)
                                }
                                .foregroundColor(context.category.accentColor)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(context.category.accentColor.opacity(0.12), in: Capsule())
                                .overlay(Capsule().stroke(context.category.accentColor.opacity(0.3)))
                            }
                        }
                    }
                    .padding(.horizontal, AdminSpacing.md)
                    .padding(.bottom, 10)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AdminSurface.control.opacity(0.92))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        context.category.accentColor.opacity(0.35),
                                        AdminSurface.hairline
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: Color.black.opacity(0.04), radius: 6, x: 0, y: 3)
            )
            .padding(.horizontal, AdminSpacing.screenMargin)
            .padding(.top, 4)
            .padding(.bottom, 6)
        }
    }
}

// MARK: - Customer Quick Dossier Modal Sheet

@available(iOS 16.0, *)
private struct CustomerQuickDossierSheet: View {
    @ObservedObject var viewModel: AdminSupportThreadViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // Avatar & Hero Name
                    VStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [Color(uiColor: .ppPrimary), Color(red: 0.94, green: 0.44, blue: 0.28)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 76, height: 76)
                                .shadow(color: Color(uiColor: .ppPrimary).opacity(0.3), radius: 12, x: 0, y: 6)

                            AdminRemoteImage(
                                urlString: viewModel.customerAvatarUrl,
                                contentMode: .fill,
                                targetSize: CGSize(width: 76, height: 76),
                                loading: { PPPeekabooAvatar(name: viewModel.customerName.isEmpty ? viewModel.title : viewModel.customerName) }
                            ) {
                                monogramLarge
                            }
                            .frame(width: 76, height: 76)
                            .clipShape(Circle())
                        }

                        VStack(spacing: 4) {
                            HStack(spacing: 6) {
                                Text(viewModel.customerName.isEmpty ? viewModel.title : viewModel.customerName)
                                    .font(AdminType.title3)
                                    .foregroundColor(AdminSurface.primaryText)

                                if viewModel.isCustomerVerified {
                                    Image(systemName: "checkmark.seal.fill")
                                        .foregroundColor(Color(uiColor: .ppInfo))
                                }
                            }

                            Text(String(format: supportText("SupportDossier_ID_Format", "معرف العميل: %@"), viewModel.customerID))
                                .font(AdminType.caption2)
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                    }
                    .padding(.top, 16)

                    // Quick Action Buttons (Call / WhatsApp / Copy ID)
                    HStack(spacing: 12) {
                        if !viewModel.customerPhone.isEmpty {
                            Button {
                                if let url = URL(string: "tel:\(viewModel.customerPhone)"), UIApplication.shared.canOpenURL(url) {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                Label(supportText("Call", "اتصال"), systemImage: "phone.fill")
                                    .font(AdminType.subheadlineBold)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(Color(uiColor: .ppSuccess), in: RoundedRectangle(cornerRadius: 12))
                                    .foregroundColor(.white)
                            }

                            Button {
                                let clean = viewModel.customerPhone.replacingOccurrences(of: "+", with: "").replacingOccurrences(of: " ", with: "")
                                if let url = URL(string: "https://wa.me/\(clean)"), UIApplication.shared.canOpenURL(url) {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                Label {
                                    Text(supportText("WhatsApp", "واتساب"))
                                } icon: {
                                    Image("whatsapp")
                                        .renderingMode(.template)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: 16, height: 16)
                                }
                                    .font(AdminType.subheadlineBold)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(Color(red: 0.15, green: 0.78, blue: 0.45), in: RoundedRectangle(cornerRadius: 12))
                                    .foregroundColor(.white)
                            }
                        }

                        Button {
                            UIPasteboard.general.string = viewModel.customerID
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        } label: {
                            Label(supportText("CopyID", "نسخ المعرف"), systemImage: "doc.on.doc")
                                .font(AdminType.subheadlineBold)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12))
                                .foregroundColor(AdminSurface.primaryText)
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(AdminSurface.hairline))
                        }
                    }
                    .padding(.horizontal, AdminSpacing.screenMargin)

                    // Profile Attributes List
                    VStack(spacing: 1) {
                        dossierRow(icon: "phone.circle.fill", label: supportText("Phone", "رقم الجوال"), value: viewModel.customerPhone.isEmpty ? supportText("NotAvailable", "غير متوفر") : viewModel.customerPhone)
                        dossierRow(icon: "envelope.circle.fill", label: supportText("Email", "البريد الإلكتروني"), value: viewModel.customerEmail.isEmpty ? supportText("NotAvailable", "غير متوفر") : viewModel.customerEmail)
                        dossierRow(icon: "calendar.circle.fill", label: supportText("Joined", "تاريخ الانضمام"), value: viewModel.customerJoinDate.isEmpty ? supportText("NotAvailable", "غير متوفر") : viewModel.customerJoinDate)
                        dossierRow(icon: "shield.lefthalf.filled", label: supportText("Status", "حالة الحساب"), value: viewModel.isCustomerVerified ? supportText("Verified", "موثق ✓") : supportText("Active", "نشط"))
                    }
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(AdminSurface.hairline))
                    .padding(.horizontal, AdminSpacing.screenMargin)
                }
                .padding(.vertical, 16)
            }
            .background(AdminSurface.background.ignoresSafeArea())
            .navigationTitle(supportText("CustomerProfile", "ملف العميل"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(supportText("Close", "إغلاق")) { dismiss() }
                }
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    private var monogramLarge: some View {
        Text(viewModel.customerName.prefix(1).uppercased())
            .font(.system(size: 32, weight: .bold))
            .foregroundColor(.white)
    }

    private func dossierRow(icon: String, label: String, value: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18))
                .foregroundColor(Color(uiColor: .ppPrimary))
                .frame(width: 28)
            Text(label)
                .font(AdminType.subheadline)
                .foregroundColor(AdminSurface.secondaryText)
            Spacer()
            Text(value)
                .font(AdminType.subheadlineBold)
                .foregroundColor(AdminSurface.primaryText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

// MARK: - Support Context Detail Modal Sheet (NextGen V6 Flight Deck HUD)

@available(iOS 16.0, *)
private struct SupportContextDetailSheet: View {
    let context: SupportChatContextDescriptor
    let viewModel: AdminSupportThreadViewModel?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var copiedToken = false
    @State private var copiedItemKey: String? = nil
    @State private var toastMessage: String? = nil
    @State private var showToast = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                AdminSurface.background.ignoresSafeArea()

                // Atmospheric Ambient Aura matching category accent color
                GeometryReader { geo in
                    RadialGradient(
                        gradient: Gradient(colors: [
                            context.category.accentColor.opacity(0.18),
                            context.category.accentColor.opacity(0.04),
                            Color.clear
                        ]),
                        center: .top,
                        startRadius: 10,
                        endRadius: geo.size.width * 0.75
                    )
                    .frame(height: 280)
                    .ignoresSafeArea()
                }

                ScrollView {
                    VStack(spacing: AdminSpacing.lg) {
                        // 1. Hero Identity Chamber
                        heroIdentityView

                        // 2. Interactive Reference Token Command Bar ("The Crypto Pass")
                        if !context.referenceId.isEmpty { referenceTokenBar }

                        // 3. Operational Context Bento Matrix
                        bentoMatrixView

                        // 4. Omnichannel Operations Dock (Direct Contact & Profile Actions)
                        omnichannelActionsDock
                    }
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.top, AdminSpacing.md)
                    .padding(.bottom, AdminSpacing.xxl)
                }

                // In-Sheet Floating Toast Banner
                if showToast, let msg = toastMessage {
                    floatingToastView(message: msg)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .zIndex(100)
                }
            }
            .navigationTitle(supportText("SupportContext_DetailTitle", "تفاصيل السياق"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    .accessibilityLabel(supportText("Close", "إغلاق"))
                }
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    // MARK: - 1. Hero Identity Chamber

    private var heroIdentityView: some View {
        VStack(spacing: AdminSpacing.md) {
            ZStack {
                // Outer subtle glow ring
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(context.category.accentColor.opacity(0.12))
                    .frame(width: 84, height: 84)

                // Main card surface
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                context.category.accentColor.opacity(0.22),
                                context.category.accentColor.opacity(0.08)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 76, height: 76)
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        context.category.accentColor.opacity(0.55),
                                        context.category.accentColor.opacity(0.10)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.5
                            )
                    )
                    .shadow(color: context.category.accentColor.opacity(0.16), radius: 12, y: 6)

                // Icon / Avatar content
                if context.category == .customerIntelligence,
                   let avatarUrl = viewModel?.customerAvatarUrl,
                   !avatarUrl.isEmpty {
                    AdminRemoteImage(
                        urlString: avatarUrl,
                        contentMode: .fill,
                        targetSize: CGSize(width: 76, height: 76),
                        loading: { PPPeekabooAvatar(name: viewModel?.customerName ?? "") }
                    ) {
                        Image(systemName: context.category.iconName)
                            .font(.system(size: 34, weight: .bold))
                            .foregroundColor(context.category.accentColor)
                    }
                    .frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                } else {
                    Image(systemName: context.category.iconName)
                        .font(.system(size: 34, weight: .bold))
                        .foregroundColor(context.category.accentColor)
                }

                // Verification micro-badge on corner (if verified customer)
                if viewModel?.isCustomerVerified ?? false {
                    ZStack {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 22, height: 22)
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 18))
                            .foregroundColor(Color(uiColor: .ppInfo))
                    }
                    .offset(x: Language.isRTL() ? -28 : 28, y: 28)
                }
            }

            // Title & Subtitle Hierarchy
            VStack(spacing: 6) {
                Text(context.title)
                    .font(AdminType.title3)
                    .foregroundColor(AdminSurface.primaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                // Twin Pill Ribbon (Category Capsule + Live Status Capsule)
                HStack(spacing: 8) {
                    // Category Capsule
                    HStack(spacing: 5) {
                        Image(systemName: context.category.iconName)
                            .font(.system(size: 10, weight: .bold))
                        Text(context.category.localizedCategoryName)
                            .font(AdminType.caption2Bold)
                    }
                    .foregroundColor(context.category.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(context.category.accentColor.opacity(0.12), in: Capsule())
                    .overlay(Capsule().stroke(context.category.accentColor.opacity(0.25), lineWidth: 0.75))

                    // Status Pill with Live Status Indicator
                    HStack(spacing: 5) {
                        Circle()
                            .fill(context.statusColor)
                            .frame(width: 6, height: 6)
                        Text(context.statusText)
                            .font(AdminType.caption2Bold)
                            .foregroundColor(context.statusColor)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(context.statusColor.opacity(0.10), in: Capsule())
                    .overlay(Capsule().stroke(context.statusColor.opacity(0.25), lineWidth: 0.75))
                }
            }
        }
        .padding(.top, 4)
    }

    // MARK: - 2. Reference Token Command Bar ("The Crypto Pass")

    private var referenceTokenBar: some View {
        Button {
            triggerCopy(text: context.referenceId, label: supportText("SupportContext_ReferenceToken", "الرمز المرجعي"))
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                copiedToken = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                withAnimation { copiedToken = false }
            }
        } label: {
            HStack(spacing: 12) {
                // Token glyph badge
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(context.category.accentColor.opacity(0.12))
                        .frame(width: 38, height: 38)
                    Image(systemName: "number")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(context.category.accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(supportText("SupportContext_ReferenceToken", "الرمز المرجعي"))
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(context.referenceId.isEmpty ? "-" : context.referenceId)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundColor(AdminSurface.primaryText)
                        .lineLimit(1)
                }

                Spacer()

                // Copy indicator button
                HStack(spacing: 4) {
                    Image(systemName: copiedToken ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11, weight: .bold))
                    Text(copiedToken ? supportText("Copied", "تم النسخ ✓") : supportText("SupportContext_TapToCopy", "اضغط للنسخ"))
                        .font(AdminType.caption2Bold)
                }
                .foregroundColor(copiedToken ? Color(uiColor: .ppSuccess) : AdminSurface.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    (copiedToken ? Color(uiColor: .ppSuccess) : AdminSurface.primary).opacity(0.10),
                    in: Capsule()
                )
                .overlay(
                    Capsule().stroke(
                        (copiedToken ? Color(uiColor: .ppSuccess) : AdminSurface.primary).opacity(0.3),
                        lineWidth: 1
                    )
                )
            }
            .padding(AdminSpacing.md)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                    .stroke(
                        copiedToken ? Color(uiColor: .ppSuccess).opacity(0.5) : AdminSurface.hairline,
                        lineWidth: copiedToken ? 1.5 : 1
                    )
            )
            .shadow(color: AdminShadow.card.color, radius: AdminShadow.card.radius, y: AdminShadow.card.y)
        }
        .buttonStyle(ScaleTouchButtonStyle())
        .accessibilityLabel("\(supportText("SupportContext_ReferenceToken", "الرمز المرجعي")): \(context.referenceId)")
        .accessibilityHint(supportText("SupportContext_TapToCopy", "اضغط للنسخ"))
    }

    // MARK: - 3. Operational Context Bento Matrix

    private var bentoMatrixView: some View {
        VStack(alignment: .leading, spacing: AdminSpacing.sm) {
            Text(supportText("SupportContext_ContextData", "بيانات السياق التشغيلي"))
                .font(AdminType.subheadlineBold)
                .foregroundColor(AdminSurface.secondaryText)
                .padding(.horizontal, 4)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                // Tile 1: Primary Metric Highlight Tile
                bentoTile(
                    icon: "sparkles",
                    iconColor: context.category.accentColor,
                    label: supportText("SupportContext_ActiveSession", "المؤشر الرئيسي"),
                    value: context.primaryMetric.isEmpty ? context.category.localizedCategoryName : context.primaryMetric,
                    canCopy: false
                )

                // Tile 2: Platform / Channel Environment
                bentoTile(
                    icon: platformIcon(for: context.platform),
                    iconColor: Color(uiColor: .ppPrimary),
                    label: supportText("SupportContext_Platform", "بيئة التشغيل"),
                    value: context.platform.isEmpty ? "iOS App" : context.platform,
                    canCopy: false
                )

                // Dynamic Metadata Tiles from Context
                ForEach(context.metadataItems) { item in
                    bentoTile(
                        icon: metadataIcon(for: item.label),
                        iconColor: metadataColor(for: item.label),
                        label: item.label,
                        value: item.value,
                        canCopy: true
                    )
                }
            }
        }
    }

    private func bentoTile(
        icon: String,
        iconColor: Color,
        label: String,
        value: String,
        canCopy: Bool
    ) -> some View {
        Button {
            guard canCopy, !value.isEmpty, value != "-" else { return }
            triggerCopy(text: value, label: label)
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                copiedItemKey = label
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                if copiedItemKey == label {
                    withAnimation { copiedItemKey = nil }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(iconColor.opacity(0.12))
                            .frame(width: 22, height: 22)
                        Image(systemName: icon)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(iconColor)
                    }

                    Text(label)
                        .font(AdminType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    if canCopy {
                        Image(systemName: copiedItemKey == label ? "checkmark.circle.fill" : "doc.on.doc")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(copiedItemKey == label ? Color(uiColor: .ppSuccess) : AdminSurface.secondaryText.opacity(0.5))
                    }
                }

                Text(value.isEmpty ? "-" : value)
                    .font(AdminType.subheadlineBold)
                    .foregroundColor(AdminSurface.primaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(AdminSpacing.md)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .topLeading)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                    .stroke(copiedItemKey == label ? Color(uiColor: .ppSuccess).opacity(0.5) : AdminSurface.hairline, lineWidth: 1)
            )
            .shadow(color: AdminShadow.card.color, radius: AdminShadow.card.radius, y: AdminShadow.card.y)
        }
        .buttonStyle(ScaleTouchButtonStyle())
        .disabled(!canCopy)
        .accessibilityLabel("\(label): \(value)")
        .accessibilityHint(canCopy ? supportText("SupportContext_TapToCopy", "اضغط للنسخ") : "")
    }

    // MARK: - 4. Omnichannel Operations Dock

    private var omnichannelActionsDock: some View {
        VStack(spacing: 10) {
            if context.category == .order, !context.rawEntityId.isEmpty {
                Button {
                    let targetOrderID = context.rawEntityId
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        NotificationCenter.default.post(
                            name: .PPAdminRouteToPaymentOrder,
                            object: nil,
                            userInfo: [PPAdminRouteToPaymentOrderIDUserInfoKey: targetOrderID]
                        )
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "bag.fill")
                            .font(.system(size: 14, weight: .bold))
                        Text(Language.isRTL() ? "فتح ملف الطلب الكامل" : "Open Full Order Dossier")
                            .font(AdminType.subheadlineBold)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(AdminSurface.primary, in: RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous))
                    .foregroundColor(.white)
                }
                .buttonStyle(ScaleTouchButtonStyle())
            }

            let phone = viewModel?.customerPhone ?? ""
            if !phone.isEmpty {
                HStack(spacing: 10) {
                    // Direct Call Button
                    Button {
                        if let url = URL(string: "tel:\(phone)"), UIApplication.shared.canOpenURL(url) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "phone.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text(supportText("Call", "اتصال"))
                                .font(AdminType.subheadlineBold)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(Color(uiColor: .ppSuccess), in: RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous))
                        .foregroundColor(.white)
                        .shadow(color: Color(uiColor: .ppSuccess).opacity(0.28), radius: 8, y: 3)
                    }
                    .buttonStyle(ScaleTouchButtonStyle())

                    // Direct WhatsApp Button
                    Button {
                        let clean = phone.replacingOccurrences(of: "+", with: "").replacingOccurrences(of: " ", with: "")
                        if let url = URL(string: "https://wa.me/\(clean)"), UIApplication.shared.canOpenURL(url) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image("whatsapp")
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 15, height: 15)
                            Text(supportText("WhatsApp", "واتساب"))
                                .font(AdminType.subheadlineBold)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(Color(red: 0.15, green: 0.78, blue: 0.45), in: RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous))
                        .foregroundColor(.white)
                        .shadow(color: Color(red: 0.15, green: 0.78, blue: 0.45).opacity(0.28), radius: 8, y: 3)
                    }
                    .buttonStyle(ScaleTouchButtonStyle())
                }
            }

            // Customer Dossier Full Access Button
            if let vm = viewModel, !vm.customerID.isEmpty {
                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        vm.isShowingCustomerDossier = true
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "person.text.rectangle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AdminSurface.primary)
                        Text(supportText("SupportContext_OpenDossier", "عرض ملف العميل الكامل"))
                            .font(AdminType.subheadlineBold)
                        Spacer()
                        Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: AdminRadius.button, style: .continuous)
                            .stroke(AdminSurface.hairline, lineWidth: 1)
                    )
                    .foregroundColor(AdminSurface.primaryText)
                }
                .buttonStyle(ScaleTouchButtonStyle())
            }
        }
        .padding(.top, 4)
    }

    // MARK: - Toast & Helpers

    private func floatingToastView(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundColor(Color(uiColor: .ppSuccess))
                .font(.system(size: 14, weight: .bold))
            Text(message)
                .font(AdminType.caption1Bold)
                .foregroundColor(AdminSurface.primaryText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color(uiColor: .ppSuccess).opacity(0.4), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.12), radius: 10, y: 5)
        .padding(.top, 12)
    }

    private func triggerCopy(text: String, label: String) {
        UIPasteboard.general.string = text
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        toastMessage = "\(label): \(supportText("Copied", "تم النسخ ✓"))"
        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
            showToast = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation(.easeOut(duration: 0.25)) {
                showToast = false
            }
        }
    }

    private func platformIcon(for platform: String) -> String {
        let p = platform.lowercased()
        if p.contains("ios") || p.contains("apple") || p.contains("iphone") {
            return "apple.logo"
        } else if p.contains("android") {
            return "phone.badge.waveform"
        } else if p.contains("web") || p.contains("console") {
            return "globe"
        }
        return "laptopcomputer.and.iphone"
    }

    private func metadataIcon(for label: String) -> String {
        let l = label.lowercased()
        if l.contains("عميل") || l.contains("customer") { return "person.fill" }
        if l.contains("منصة") || l.contains("platform") { return "laptopcomputer.and.iphone" }
        if l.contains("عضو") || l.contains("member") || l.contains("joined") || l.contains("تاريخ") || l.contains("date") { return "calendar" }
        if l.contains("جوال") || l.contains("phone") { return "phone.fill" }
        if l.contains("بريد") || l.contains("email") { return "envelope.fill" }
        if l.contains("طلب") || l.contains("order") { return "bag.fill" }
        if l.contains("سعر") || l.contains("price") || l.contains("مقابل") || l.contains("fee") { return "banknote.fill" }
        if l.contains("سلالة") || l.contains("breed") || l.contains("نوع") { return "pawprint.fill" }
        if l.contains("حالة") || l.contains("status") { return "shield.checkerboard" }
        return "info.circle.fill"
    }

    private func metadataColor(for label: String) -> Color {
        let l = label.lowercased()
        if l.contains("عميل") || l.contains("customer") { return Color(uiColor: .ppPrimary) }
        if l.contains("جوال") || l.contains("phone") { return Color(uiColor: .ppSuccess) }
        if l.contains("عضو") || l.contains("تاريخ") || l.contains("date") { return Color.purple }
        if l.contains("طلب") || l.contains("order") { return Color(red: 0.94, green: 0.44, blue: 0.28) }
        if l.contains("سعر") || l.contains("price") { return Color(red: 0.15, green: 0.78, blue: 0.45) }
        return AdminSurface.primary
    }
}

// MARK: - Scale Touch Button Style

private struct ScaleTouchButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: - Media Preview, Audio Playback & Staff Image Upload Helpers

private enum SupportMediaPreviewKind: Equatable {
    case image(URL)
    case video(URL)
}

private struct SupportMediaPreviewItem: Identifiable, Equatable {
    let id: String
    let kind: SupportMediaPreviewKind
    let caption: String
    let senderLabel: String

    var shareURL: URL {
        switch kind {
        case .image(let url): return url
        case .video(let url): return url
        }
    }
}

private struct SupportPickerSourceItem: Identifiable {
    let id = UUID()
    let sourceType: UIImagePickerController.SourceType
}

private struct SupportPendingImageItem: Identifiable {
    let id = UUID()
    let image: UIImage
}

@MainActor
private final class SupportAudioPlaybackController: ObservableObject {
    @Published private(set) var activeMessageID: String?
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0

    private nonisolated(unsafe) var player: AVPlayer?
    private nonisolated(unsafe) var timeObserver: Any?
    private nonisolated(unsafe) var endObserver: NSObjectProtocol?

    deinit {
        if let observer = timeObserver, let player {
            player.removeTimeObserver(observer)
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        player?.pause()
    }

    func toggle(messageID: String, urlString: String, fallbackDuration: TimeInterval) {
        guard let url = AdminRemoteImageCache.sanitizeURL(from: urlString) else { return }

        if activeMessageID == messageID, let player {
            if isPlaying {
                player.pause()
                isPlaying = false
            } else {
                if duration > 0 && currentTime >= duration - 0.15 {
                    player.seek(to: .zero)
                    currentTime = 0
                }
                configureAudioSession()
                player.play()
                isPlaying = true
            }
            return
        }

        stop()
        configureAudioSession()

        let item = AVPlayerItem(url: url)
        let newPlayer = AVPlayer(playerItem: item)
        player = newPlayer
        activeMessageID = messageID
        duration = max(fallbackDuration, 0)
        currentTime = 0
        isPlaying = true

        let interval = CMTime(seconds: 0.15, preferredTimescale: 600)
        timeObserver = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, self.activeMessageID == messageID else { return }
                let sec = time.seconds
                if sec.isFinite && sec >= 0 {
                    self.currentTime = sec
                }
                if let itemDuration = self.player?.currentItem?.duration.seconds,
                   itemDuration.isFinite && itemDuration > 0 {
                    self.duration = itemDuration
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.activeMessageID == messageID else { return }
                self.isPlaying = false
                self.currentTime = 0
                self.player?.seek(to: .zero)
            }
        }

        newPlayer.play()
    }

    func stop() {
        if let observer = timeObserver, let player {
            player.removeTimeObserver(observer)
            timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player?.pause()
        player = nil
        activeMessageID = nil
        isPlaying = false
        currentTime = 0
        duration = 0
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }
}

@available(iOS 16.0, *)
private struct SupportMediaPreviewSheet: View {
    let item: SupportMediaPreviewItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1.0
    @State private var committedScale: CGFloat = 1.0
    @State private var videoPlayer: AVPlayer?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                switch item.kind {
                case .image(let url):
                    AdminRemoteImage(
                        url: url,
                        contentMode: .fit,
                        loading: { PPPeekabooMedia(kind: .photo) }
                    ) {
                        Image(systemName: "photo")
                            .font(.system(size: 36, weight: .regular))
                            .foregroundColor(.white.opacity(0.6))
                    }
                    .scaleEffect(scale)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = min(max(committedScale * value, 1.0), 4.0)
                            }
                            .onEnded { _ in
                                committedScale = scale
                            }
                    )
                    .onTapGesture(count: 2) {
                        let next: CGFloat = committedScale > 1.2 ? 1.0 : 2.5
                        if reduceMotion {
                            scale = next
                            committedScale = next
                        } else {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                                scale = next
                                committedScale = next
                            }
                        }
                    }

                case .video(let url):
                    if let videoPlayer {
                        VideoPlayer(player: videoPlayer)
                            .ignoresSafeArea(edges: .bottom)
                    } else {
                        ProgressView().tint(.white)
                            .onAppear {
                                let player = AVPlayer(url: url)
                                videoPlayer = player
                                player.play()
                            }
                    }
                }

                if !item.caption.isEmpty {
                    VStack {
                        Spacer()
                        Text(item.caption)
                            .font(AdminType.callout)
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity)
                            .background(.ultraThinMaterial.opacity(0.9))
                    }
                }
            }
            .navigationTitle(item.senderLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(supportText("SupportChats_MediaViewerClose", "إغلاق")) {
                        dismiss()
                    }
                    .foregroundColor(.white)
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: item.shareURL) {
                        Image(systemName: "square.and.arrow.up")
                            .foregroundColor(.white)
                    }
                    .accessibilityLabel(supportText("SupportChats_MediaViewerShare", "مشاركة"))
                }
            }
            .onDisappear {
                videoPlayer?.pause()
                videoPlayer = nil
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }
}

private struct SupportImagePickerSheet: UIViewControllerRepresentable {
    let sourceType: UIImagePickerController.SourceType
    let onImagePicked: (UIImage) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onImagePicked: onImagePicked, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(sourceType) ? sourceType : .photoLibrary
        picker.mediaTypes = ["public.image"]
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImagePicked: (UIImage) -> Void
        let onCancel: () -> Void

        init(onImagePicked: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onImagePicked = onImagePicked
            self.onCancel = onCancel
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage)
            if let image {
                onImagePicked(image)
            } else {
                onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}

@available(iOS 16.0, *)
private struct SupportImageConfirmationSheet: View {
    let image: UIImage
    @State private var caption: String = ""
    let onSend: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: AdminSpacing.md) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 360)
                    .clipShape(RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: AdminRadius.card, style: .continuous)
                            .stroke(AdminSurface.hairline)
                    )
                    .padding(.horizontal, AdminSpacing.screenMargin)

                TextField(
                    supportText("SupportChats_ImageCaptionPlaceholder", "إضافة تعليق اختياري…"),
                    text: $caption,
                    axis: .vertical
                )
                .lineLimit(1...4)
                .font(AdminType.callout)
                .padding(.horizontal, AdminSpacing.md)
                .padding(.vertical, 10)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.large))
                .overlay(RoundedRectangle(cornerRadius: AdminRadius.large).stroke(AdminSurface.hairline))
                .padding(.horizontal, AdminSpacing.screenMargin)

                Spacer()
            }
            .padding(.top, AdminSpacing.md)
            .background(AdminSurface.background.ignoresSafeArea())
            .navigationTitle(supportText("SupportChats_ImagePreviewTitle", "إرسال صورة للعميل"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(supportText("Cancel", "إلغاء"), action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(supportText("SupportChats_Send", "إرسال")) {
                        onSend(caption)
                    }
                    .font(AdminType.calloutBold)
                }
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }
}

// MARK: - Thread View

@available(iOS 16.0, *)
struct SupportThreadView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var viewModel: AdminSupportThreadViewModel
    @StateObject private var audioPlayer = SupportAudioPlaybackController()
    @FocusState private var composerFocused: Bool
    @State private var isShowingStickerPicker = false
    @State private var mediaPreviewItem: SupportMediaPreviewItem?
    @State private var pickerSourceItem: SupportPickerSourceItem?
    @State private var pendingImageItem: SupportPendingImageItem?

    init(thread: SupportThread, currentUID: String, canManage: Bool) {
        _viewModel = StateObject(wrappedValue: AdminSupportThreadViewModel(
            thread: thread,
            currentUID: currentUID,
            canManage: canManage
        ))
    }

    var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                // 1. Redesigned Top Bar with Name & Avatar
                SupportThreadTopBar(viewModel: viewModel, onBack: { dismiss() })

                // 1b. Assignment & Collision Ownership Bar
                if viewModel.canManage && viewModel.allowsReply {
                    SupportAssignmentControlStrip(viewModel: viewModel)
                }

                // 2. Reimagined Chat Context Flight Deck HUD
                SupportChatContextFlightDeck(viewModel: viewModel)

                Divider().background(AdminSurface.hairline)

                // 3. Message Timeline
                timeline
            }

            if viewModel.isUpdatingStatus {
                AdminLoadingOverlay(message: supportText("SupportChats_StatusUpdating", "جارٍ تحديث حالة المحادثة…"))
                    .background(Color.black.opacity(0.08))
                    .accessibilityAddTraits(.isModal)
            }
        }
        .safeAreaInset(edge: .bottom) { composer }
        .sheet(isPresented: $viewModel.isShowingCustomerDossier) {
            CustomerQuickDossierSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $viewModel.isShowingContextDetail) {
            if let context = viewModel.chatContext {
                SupportContextDetailSheet(context: context, viewModel: viewModel)
            }
        }
        .sheet(isPresented: $isShowingStickerPicker) {
            PPAdminStickerPickerSheet { sticker in
                viewModel.sendSticker(sticker)
            }
        }
        .sheet(item: $pickerSourceItem) { sourceItem in
            SupportImagePickerSheet(
                sourceType: sourceItem.sourceType,
                onImagePicked: { image in
                    pickerSourceItem = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        pendingImageItem = SupportPendingImageItem(image: image)
                    }
                },
                onCancel: {
                    pickerSourceItem = nil
                }
            )
            .ignoresSafeArea()
        }
        .sheet(item: $pendingImageItem) { item in
            SupportImageConfirmationSheet(
                image: item.image,
                onSend: { caption in
                    pendingImageItem = nil
                    viewModel.sendImageReply(item.image, caption: caption)
                },
                onCancel: {
                    pendingImageItem = nil
                }
            )
        }
        .fullScreenCover(item: $mediaPreviewItem) { item in
            SupportMediaPreviewSheet(item: item)
        }
        .onAppear { viewModel.start() }
        .onDisappear {
            audioPlayer.stop()
            viewModel.stop()
        }
        .alert(
            supportText("Error_Title", "خطأ"),
            isPresented: Binding(
                get: { viewModel.alertMessage != nil },
                set: { if !$0 { viewModel.alertMessage = nil } }
            )
        ) {
            Button(supportText("OK", "موافق")) {}
        } message: {
            Text(viewModel.alertMessage ?? "")
        }
    }

    // MARK: Timeline

    @ViewBuilder
    private var timeline: some View {
        if viewModel.isLoading && viewModel.messages.isEmpty {
            VStack(spacing: AdminSpacing.md) {
                ProgressView().tint(AdminSurface.primary)
                Text(supportText("SupportChats_MessagesLoading", "جارٍ تحميل الرسائل…"))
                    .font(AdminType.callout)
                    .foregroundColor(AdminSurface.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.hasMessagesError {
            VStack(spacing: AdminSpacing.md) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 32, weight: .light))
                    .foregroundColor(AdminSurface.secondaryText.opacity(0.5))
                Text(supportText("SupportChats_MessagesError", "تعذر تحميل هذه المحادثة."))
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.primaryText)
                    .multilineTextAlignment(.center)
                Button {
                    viewModel.listenMessages()
                } label: {
                    Text(supportText("TryAgain", "إعادة المحاولة"))
                        .font(AdminType.captionBold)
                        .padding(.horizontal, AdminSpacing.lg)
                        .frame(minHeight: AdminTouchTarget.minimum)
                }
                .buttonStyle(.borderedProminent)
                .tint(AdminSurface.primary)
            }
            .padding(.horizontal, AdminSpacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.messages.isEmpty {
            VStack(spacing: AdminSpacing.sm) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 32, weight: .light))
                    .foregroundColor(AdminSurface.secondaryText.opacity(0.5))
                Text(supportText("SupportChats_MessagesEmpty", "لا توجد رسائل بعد."))
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: AdminSpacing.sm) {
                        ForEach(viewModel.messages) { message in
                            SupportMessageBubble(
                                message: message,
                                audioPlayer: audioPlayer,
                                onOpenMedia: { item in
                                    audioPlayer.stop()
                                    mediaPreviewItem = item
                                },
                                onOpenOrder: { orderID in
                                    NotificationCenter.default.post(
                                        name: .PPAdminRouteToPaymentOrder,
                                        object: nil,
                                        userInfo: [PPAdminRouteToPaymentOrderIDUserInfoKey: orderID]
                                    )
                                }
                            )
                            .id(message.id)
                        }
                        Color.clear.frame(height: 1).id(supportTimelineAnchor)
                    }
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.vertical, AdminSpacing.md)
                }
                .onAppear { scrollToEnd(proxy, animated: false) }
                .onChange(of: viewModel.messages.count) { _ in
                    scrollToEnd(proxy, animated: !reduceMotion)
                }
            }
        }
    }

    private var supportTimelineAnchor: String { "pp.support.timeline.end" }

    private func scrollToEnd(_ proxy: ScrollViewProxy, animated: Bool) {
        guard !viewModel.messages.isEmpty else { return }
        if animated {
            withAnimation(AdminAnimation.standard) {
                proxy.scrollTo(supportTimelineAnchor, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(supportTimelineAnchor, anchor: .bottom)
        }
    }

    // MARK: Composer

    private var composer: some View {
        VStack(spacing: AdminSpacing.xs) {
            if viewModel.isUploadingMedia {
                HStack(spacing: AdminSpacing.sm) {
                    ProgressView(value: viewModel.mediaUploadProgress, total: 1.0)
                        .tint(AdminSurface.primary)
                    Text("\(Int((viewModel.mediaUploadProgress * 100).rounded()))%")
                        .font(AdminType.caption2Bold.monospacedDigit())
                        .foregroundColor(AdminSurface.secondaryText)
                }
                .padding(.horizontal, 4)
            }

            HStack(spacing: AdminSpacing.xs) {
                Menu {
                    Button {
                        composerFocused = false
                        pickerSourceItem = SupportPickerSourceItem(sourceType: .photoLibrary)
                    } label: {
                        Label(
                            supportText("SupportChats_AttachPhotoLibrary", "اختيار صورة من المعرض"),
                            systemImage: "photo.on.rectangle"
                        )
                    }

                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            composerFocused = false
                            pickerSourceItem = SupportPickerSourceItem(sourceType: .camera)
                        } label: {
                            Label(
                                supportText("SupportChats_AttachCamera", "التقاط صورة بالكاميرا"),
                                systemImage: "camera"
                            )
                        }
                    }

                    if let context = viewModel.chatContext,
                       context.category == .order,
                       !context.rawEntityId.isEmpty {
                        Button {
                            composerFocused = false
                            viewModel.sendOrderCardReply(orderID: context.rawEntityId)
                        } label: {
                            Label(
                                supportText("SupportChats_AttachOrderCard", "إرسال بطاقة الطلب في المحادثة"),
                                systemImage: "bag.fill"
                            )
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(viewModel.canSendMedia ? AdminSurface.primary : AdminSurface.secondaryText.opacity(0.6))
                        .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                        .background(AdminSurface.control, in: Circle())
                        .overlay(Circle().stroke(AdminSurface.hairline))
                }
                .disabled(!viewModel.canSendMedia)
                .opacity(viewModel.canSendMedia ? 1 : 0.42)
                .accessibilityLabel(supportText("SupportChats_Attach", "إرفاق"))

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    isShowingStickerPicker = true
                } label: {
                    Image(systemName: "face.smiling")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(viewModel.canSendSticker ? AdminSurface.primary : AdminSurface.secondaryText.opacity(0.6))
                        .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                        .background(AdminSurface.control, in: Circle())
                        .overlay(Circle().stroke(AdminSurface.hairline))
                }
                .disabled(!viewModel.canSendSticker)
                .opacity(viewModel.canSendSticker ? 1 : 0.42)
                .accessibilityLabel(supportText("SupportChats_Stickers", "ملصقات"))

                TextField(
                    viewModel.composerPlaceholder,
                    text: $viewModel.draft
                )
                .font(AdminType.callout)
                .foregroundColor(AdminSurface.primaryText)
                .focused($composerFocused)
                .submitLabel(.send)
                .disabled(!viewModel.canManage || !viewModel.allowsReply || viewModel.isAssignedToOther || viewModel.isSending || viewModel.isUploadingMedia || viewModel.isUpdatingStatus)
                .padding(.horizontal, AdminSpacing.md)
                .frame(minHeight: AdminTouchTarget.minimum)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: AdminRadius.large))
                .overlay(RoundedRectangle(cornerRadius: AdminRadius.large).stroke(AdminSurface.hairline))
                .opacity((viewModel.isSending || viewModel.isUploadingMedia) ? 0.68 : 1)
                .onSubmit { viewModel.send() }

                Button {
                    composerFocused = false
                    viewModel.send()
                } label: {
                    Image(systemName: (viewModel.isSending || viewModel.isUploadingMedia) ? "ellipsis" : "paperplane.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: AdminTouchTarget.minimum, height: AdminTouchTarget.minimum)
                        .background(AdminSurface.primary, in: Circle())
                }
                .disabled(!viewModel.canSend)
                .opacity(viewModel.canSend ? 1 : 0.42)
                .accessibilityLabel(supportText("SupportChats_Send", "إرسال"))
                .accessibilityHint(supportText("SupportChats_SendHint", "يُرسل هذا الرد باسم دعم بيور بتس الرسمي."))
            }

            if viewModel.canManage && !viewModel.allowsReply {
                Text(supportText("SupportChats_ReopenToReply", "اضبط الحالة على نشطة قبل الرد."))
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, AdminSpacing.screenMargin)
        .padding(.vertical, AdminSpacing.sm)
        .background(.ultraThinMaterial)
    }
}

// MARK: - Message Bubble

private struct SupportMessageBubble: View {
    let message: SupportMessage
    @ObservedObject var audioPlayer: SupportAudioPlaybackController
    let onOpenMedia: (SupportMediaPreviewItem) -> Void
    let onOpenOrder: (String) -> Void

    private var senderLabel: String {
        message.isOfficial
            ? supportText("SupportChats_MessageOfficial", "دعم بيور بتس الرسمي")
            : supportText("SupportChats_MessageCustomer", "العميل")
    }

    private var systemBannerText: String {
        let isRTL = Language.isRTL()
        let agent = message.systemAgentName.trimmingCharacters(in: .whitespacesAndNewlines)
        let isolated = agent.isEmpty ? "" : "\u{2068}\(agent)\u{2069}"
        switch message.systemEvent {
        case "waiting":
            return isRTL ? "بانتظار انضمام أحد موظفي الدعم." : "Waiting for a support agent to join."
        case "agent_joined":
            if !isolated.isEmpty {
                return isRTL ? "انضم \(isolated) إلى المحادثة." : "\(isolated) has joined the conversation."
            }
            return isRTL ? "انضم أحد موظفي الدعم إلى المحادثة." : "A support agent has joined the conversation."
        case "agent_transferred":
            if !isolated.isEmpty {
                return isRTL ? "تم تحويل محادثتك إلى \(isolated)." : "Your conversation has been transferred to \(isolated)."
            }
            return isRTL ? "تم تحويل محادثتك إلى موظف دعم آخر." : "Your conversation has been transferred to another support agent."
        case "agent_left":
            if !isolated.isEmpty {
                return isRTL ? "غادر \(isolated) المحادثة." : "\(isolated) has left the conversation."
            }
            return isRTL ? "غادر موظف الدعم المحادثة." : "The support agent has left the conversation."
        default:
            return message.text
        }
    }

    var body: some View {
        if message.isSystem {
            HStack {
                Spacer(minLength: 16)
                Text(systemBannerText)
                    .font(PPBeirutiFont.medium(12.5, relativeTo: .caption))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Color(.secondarySystemFill), in: Capsule())
                Spacer(minLength: 16)
            }
            .padding(.vertical, 4)
        } else {
            HStack {
                if message.isOfficial { Spacer(minLength: 36) }

                Group {
                    if message.isSticker {
                        stickerBubble
                    } else if let orderCard = message.orderCard, !message.isDeleted {
                        orderCardBubble(orderCard)
                    } else if message.isImage {
                        imageBubble
                    } else if message.isVideo {
                        videoBubble
                    } else if message.isAudio {
                        audioBubble
                    } else if message.isFile {
                        fileBubble
                    } else {
                        textBubble
                    }
                }

                if !message.isOfficial { Spacer(minLength: 36) }
            }
        }
    }

    private func orderCardBubble(_ card: SupportOrderCard) -> some View {
        let statusInfo = card.statusDisplay
        let defaultOrderCaption = "Order #\(card.orderNumber)"
        let extraCaption = message.captionText == defaultOrderCaption ? "" : message.captionText

        return VStack(alignment: message.isOfficial ? .trailing : .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    if !card.firstItemImageUrl.isEmpty {
                        AdminRemoteImage(
                            urlString: card.firstItemImageUrl,
                            contentMode: .fill,
                            targetSize: CGSize(width: 52, height: 52)
                        ) {
                            orderIconTile
                        }
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        orderIconTile
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("#\(card.orderNumber)")
                                .font(AdminType.calloutBold)
                                .foregroundColor(AdminSurface.primaryText)
                                .lineLimit(1)

                            Text(supportText("SupportChats_OrderCardBadge", "طلب مرتبط"))
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(AdminSurface.primary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(AdminSurface.primary.opacity(0.12), in: Capsule())
                        }

                        if !card.firstItemTitle.isEmpty {
                            Text(card.firstItemTitle)
                                .font(AdminType.caption1)
                                .foregroundColor(AdminSurface.secondaryText)
                                .lineLimit(1)
                        }

                        HStack(spacing: 6) {
                            Text(card.formattedTotal)
                                .font(AdminType.caption1Bold.monospacedDigit())
                                .foregroundColor(AdminSurface.primaryText)
                            Text("·")
                                .foregroundColor(AdminSurface.secondaryText)
                            Text(card.formattedItemCount)
                                .font(AdminType.caption2)
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusInfo.color)
                            .frame(width: 6, height: 6)
                        Text(statusInfo.title)
                            .font(AdminType.caption2Bold)
                            .foregroundColor(statusInfo.color)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(statusInfo.color.opacity(0.12), in: Capsule())

                    Spacer(minLength: 4)

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onOpenOrder(card.orderId)
                    } label: {
                        HStack(spacing: 4) {
                            Text(supportText("SupportChats_OrderCardOpen", "فتح الطلب"))
                                .font(AdminType.caption2Bold)
                            Image(systemName: Language.isRTL() ? "chevron.left" : "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 30)
                        .background(AdminSurface.primary, in: Capsule())
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: 300, alignment: .leading)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AdminSurface.primary.opacity(0.28), lineWidth: 1)
            )

            if !extraCaption.isEmpty {
                Text(extraCaption)
                    .font(AdminType.callout)
                    .foregroundColor(AdminSurface.primaryText)
                    .multilineTextAlignment(message.isOfficial ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }

            metadataRow
                .padding(.horizontal, 4)
        }
        .padding(8)
        .background(
            message.isOfficial
                ? AdminSurface.primary.opacity(0.10)
                : AdminSurface.control,
            in: RoundedRectangle(cornerRadius: AdminRadius.large)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.large)
                .stroke(message.isOfficial ? AdminSurface.primary.opacity(0.22) : AdminSurface.hairline)
        )
    }

    private var orderIconTile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AdminSurface.primary.opacity(0.12))
                .frame(width: 52, height: 52)
            Image(systemName: "bag.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(AdminSurface.primary)
        }
    }

    private var imageBubble: some View {
        VStack(alignment: message.isOfficial ? .trailing : .leading, spacing: 6) {
            if let urlString = message.fileURL,
               let resolvedURL = AdminRemoteImageCache.sanitizeURL(from: urlString) {
                Button {
                    onOpenMedia(SupportMediaPreviewItem(
                        id: message.id,
                        kind: .image(resolvedURL),
                        caption: message.captionText,
                        senderLabel: senderLabel
                    ))
                } label: {
                    AdminRemoteImage(
                        urlString: urlString,
                        contentMode: .fill,
                        targetSize: CGSize(width: 248, height: 220),
                        loading: { PPPeekabooMedia(kind: .photo) }
                    ) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(AdminSurface.control)
                            Image(systemName: "photo")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                    }
                    .frame(width: 236, height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .padding(6)
                            .background(Color.black.opacity(0.48), in: Circle())
                            .padding(8)
                    }
                }
                .buttonStyle(PlainButtonStyle())
            }

            if !message.captionText.isEmpty {
                Text(message.captionText)
                    .font(AdminType.callout)
                    .foregroundColor(AdminSurface.primaryText)
                    .multilineTextAlignment(message.isOfficial ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }

            metadataRow
                .padding(.horizontal, 4)
        }
        .padding(8)
        .background(
            message.isOfficial
                ? AdminSurface.primary.opacity(0.14)
                : AdminSurface.surface,
            in: RoundedRectangle(cornerRadius: AdminRadius.large)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.large)
                .stroke(message.isOfficial ? AdminSurface.primary.opacity(0.22) : AdminSurface.hairline)
        )
    }

    private var videoBubble: some View {
        VStack(alignment: message.isOfficial ? .trailing : .leading, spacing: 6) {
            if let urlString = message.fileURL,
               let resolvedURL = AdminRemoteImageCache.sanitizeURL(from: urlString) {
                Button {
                    onOpenMedia(SupportMediaPreviewItem(
                        id: message.id,
                        kind: .video(resolvedURL),
                        caption: message.captionText,
                        senderLabel: senderLabel
                    ))
                } label: {
                    ZStack {
                        if let thumb = message.thumbnailURL, !thumb.isEmpty {
                            AdminRemoteImage(
                                urlString: thumb,
                                contentMode: .fill,
                                targetSize: CGSize(width: 248, height: 180)
                            ) {
                                Color.black.opacity(0.8)
                            }
                        } else {
                            Color.black.opacity(0.82)
                        }

                        Color.black.opacity(0.25)

                        Image(systemName: "play.fill")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 52, height: 52)
                            .background(.ultraThinMaterial, in: Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 1))
                    }
                    .frame(width: 236, height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 4) {
                            Image(systemName: "video.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text(message.mediaDuration > 0
                                 ? message.formattedDuration
                                 : supportText("SupportChats_MessageVideo", "رسالة فيديو"))
                                .font(AdminType.caption2Bold.monospacedDigit())
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.58), in: Capsule())
                        .padding(8)
                    }
                }
                .buttonStyle(PlainButtonStyle())
            }

            if !message.captionText.isEmpty {
                Text(message.captionText)
                    .font(AdminType.callout)
                    .foregroundColor(AdminSurface.primaryText)
                    .multilineTextAlignment(message.isOfficial ? .trailing : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }

            metadataRow
                .padding(.horizontal, 4)
        }
        .padding(8)
        .background(
            message.isOfficial
                ? AdminSurface.primary.opacity(0.14)
                : AdminSurface.surface,
            in: RoundedRectangle(cornerRadius: AdminRadius.large)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.large)
                .stroke(message.isOfficial ? AdminSurface.primary.opacity(0.22) : AdminSurface.hairline)
        )
    }

    private var audioBubble: some View {
        let isCurrent = audioPlayer.activeMessageID == message.id
        let isPlaying = isCurrent && audioPlayer.isPlaying
        let totalDur = isCurrent && audioPlayer.duration > 0 ? audioPlayer.duration : message.mediaDuration
        let elapsed = isCurrent ? audioPlayer.currentTime : 0
        let progress = totalDur > 0 ? min(1, max(0, elapsed / totalDur)) : 0
        let bars: [Double] = message.waveform.isEmpty
            ? [0.35, 0.72, 0.50, 0.88, 0.42, 0.95, 0.60, 0.78, 0.45, 0.85, 0.52, 0.68, 0.40, 0.75, 0.55, 0.35]
            : Array(message.waveform.prefix(20))

        return VStack(alignment: message.isOfficial ? .trailing : .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    if let urlString = message.fileURL {
                        audioPlayer.toggle(
                            messageID: message.id,
                            urlString: urlString,
                            fallbackDuration: message.mediaDuration
                        )
                    }
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 40, height: 40)
                        .background(AdminSurface.primary, in: Circle())
                }
                .accessibilityLabel(
                    isPlaying
                        ? supportText("SupportChats_AudioPause", "إيقاف مؤقت")
                        : supportText("SupportChats_AudioPlay", "تشغيل الرسالة الصوتية")
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 3) {
                        ForEach(Array(bars.enumerated()), id: \.offset) { index, amp in
                            let ratio = Double(index + 1) / Double(max(bars.count, 1))
                            let filled = isCurrent && ratio <= progress
                            Capsule()
                                .fill(filled ? AdminSurface.primary : AdminSurface.secondaryText.opacity(0.35))
                                .frame(width: 3, height: max(6, CGFloat(amp) * 22))
                        }
                    }
                    .frame(height: 24)

                    HStack {
                        Text(formatSeconds(isCurrent ? elapsed : totalDur))
                            .font(AdminType.caption2.monospacedDigit())
                            .foregroundColor(AdminSurface.secondaryText)
                        Spacer(minLength: 8)
                        Text(supportText("SupportChats_MessageAudio", "رسالة صوتية"))
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }
                .frame(minWidth: 140)
            }

            metadataRow
        }
        .padding(.horizontal, AdminSpacing.md)
        .padding(.vertical, AdminSpacing.sm)
        .background(
            message.isOfficial
                ? AdminSurface.primary.opacity(0.14)
                : AdminSurface.surface,
            in: RoundedRectangle(cornerRadius: AdminRadius.large)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.large)
                .stroke(message.isOfficial ? AdminSurface.primary.opacity(0.22) : AdminSurface.hairline)
        )
    }

    private var fileBubble: some View {
        VStack(alignment: message.isOfficial ? .trailing : .leading, spacing: 6) {
            Button {
                if let urlString = message.fileURL,
                   let url = AdminRemoteImageCache.sanitizeURL(from: urlString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(AdminSurface.primary)
                        .frame(width: 40, height: 40)
                        .background(AdminSurface.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.captionText.isEmpty ? supportText("SupportChats_MessageFile", "رسالة ملف") : message.captionText)
                            .font(AdminType.calloutBold)
                            .foregroundColor(AdminSurface.primaryText)
                            .lineLimit(2)
                        HStack(spacing: 6) {
                            if let mime = message.mimeType, !mime.isEmpty {
                                Text(mime)
                                    .font(AdminType.caption2)
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .lineLimit(1)
                            }
                            if !message.formattedFileSize.isEmpty {
                                Text(message.formattedFileSize)
                                    .font(AdminType.caption2.monospacedDigit())
                                    .foregroundColor(AdminSurface.secondaryText)
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(AdminSurface.primary)
                }
                .frame(minWidth: 200, maxWidth: 260)
            }
            .buttonStyle(PlainButtonStyle())
            .accessibilityLabel(supportText("SupportChats_OpenFile", "فتح الملف"))

            metadataRow
        }
        .padding(.horizontal, AdminSpacing.md)
        .padding(.vertical, AdminSpacing.sm)
        .background(
            message.isOfficial
                ? AdminSurface.primary.opacity(0.14)
                : AdminSurface.surface,
            in: RoundedRectangle(cornerRadius: AdminRadius.large)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.large)
                .stroke(message.isOfficial ? AdminSurface.primary.opacity(0.22) : AdminSurface.hairline)
        )
    }

    private var textBubble: some View {
        VStack(alignment: message.isOfficial ? .trailing : .leading, spacing: 3) {
            Text(message.text)
                .font(AdminType.callout)
                .foregroundColor(message.isDeleted ? AdminSurface.secondaryText : AdminSurface.primaryText)
                .italic(message.isDeleted)
                .multilineTextAlignment(message.isOfficial ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)

            metadataRow
        }
        .padding(.horizontal, AdminSpacing.md)
        .padding(.vertical, AdminSpacing.sm)
        .background(
            message.isOfficial
                ? AdminSurface.primary.opacity(0.14)
                : AdminSurface.surface,
            in: RoundedRectangle(cornerRadius: AdminRadius.large)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AdminRadius.large)
                .stroke(message.isOfficial ? AdminSurface.primary.opacity(0.22) : AdminSurface.hairline)
        )
    }

    private var stickerBubble: some View {
        VStack(alignment: message.isOfficial ? .trailing : .leading, spacing: 4) {
            Group {
                if let urlString = message.fileURL, !urlString.isEmpty {
                    AdminRemoteImage(
                        urlString: urlString,
                        contentMode: .fit,
                        targetSize: CGSize(width: 136, height: 136),
                        loading: { PPPeekabooMedia(kind: .sticker) }
                    ) {
                        VStack(spacing: 4) {
                            Image(systemName: "photo")
                                .font(.system(size: 24))
                                .foregroundColor(AdminSurface.secondaryText)
                            Text(message.text.isEmpty ? "🐾" : message.text)
                                .font(AdminType.caption2)
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                        .frame(width: 136, height: 136)
                        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.large))
                    }
                    .frame(width: 136, height: 136)
                    .shadow(color: Color.black.opacity(0.12), radius: 6, x: 0, y: 3)
                } else {
                    VStack(spacing: 4) {
                        ProgressView()
                            .tint(AdminSurface.primary)
                        Text(message.text.isEmpty ? "🐾" : message.text)
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    .frame(width: 136, height: 136)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: AdminRadius.large))
                }
            }

            metadataRow
                .padding(.horizontal, 4)
        }
    }

    private var metadataRow: some View {
        HStack(spacing: 4) {
            Text(senderLabel)
                .font(AdminType.caption2Bold)
                .foregroundColor(AdminSurface.secondaryText.opacity(0.9))
            if !message.relativeDate.isEmpty {
                Text("·")
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText.opacity(0.6))
                Text(message.relativeDate)
                    .font(AdminType.caption2)
                    .foregroundColor(AdminSurface.secondaryText.opacity(0.9))
            }
        }
    }

    private func formatSeconds(_ value: TimeInterval) -> String {
        let total = max(0, Int(value.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Cross-Surface Staff -> Customer Support Chat Launcher

@available(iOS 16.0, *)
@MainActor
enum AdminSupportChatLauncher {
    struct Presentation: Identifiable, Equatable, Sendable {
        var id: String { thread.id }
        let thread: SupportThread
        let currentUID: String
        let canManage: Bool
    }

    private static let errorDomain = "PPAdminSupportChatLauncher"

    nonisolated static func canonicalCustomerThreadID(customerUID: String) -> String {
        let clean = customerUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        return [clean, SupportContract.officialSupportUserID].sorted().joined(separator: "_")
    }

    static func currentStaffCapabilities() -> (canView: Bool, canManage: Bool, staffUID: String) {
        guard let staff = PPStaffAuth.shared().cachedCurrentStaff,
              staff.isActive() else {
            return (false, false, "")
        }
        let isAdmin = staff.isAdmin()
        let canManage = isAdmin || staff.hasPermission(kStaffPermSupportManage)
        let canView = canManage || staff.hasAnyPermission([kStaffPermSupportView, kStaffPermSupportManage])
        let authUID = Auth.auth().currentUser?.uid ?? ""
        let resolvedUID = authUID.isEmpty ? staff.uid : authUID
        return (canView && !resolvedUID.isEmpty, canManage && !resolvedUID.isEmpty, resolvedUID)
    }

    private nonisolated static func buildPresentation(
        from rawData: [String: Any],
        resolvedThreadID: String,
        customerUID: String,
        customerName: String,
        customerPhotoURL: String,
        orderID: String,
        staffUID: String,
        canManage: Bool
    ) -> Presentation {
        var merged = rawData
        if supportTrimmed(merged["customerId"]).isEmpty {
            merged["customerId"] = customerUID
        }
        if supportTrimmed(merged["conversationType"]).isEmpty {
            merged["conversationType"] = "user_support"
        }
        if !customerName.isEmpty {
            var memberNames = (merged["memberNames"] as? [String: Any]) ?? [:]
            if supportTrimmed(memberNames[customerUID]).isEmpty {
                memberNames[customerUID] = customerName
            }
            merged["memberNames"] = memberNames
            if supportTrimmed(merged["customerName"]).isEmpty {
                merged["customerName"] = customerName
            }
        }
        if !customerPhotoURL.isEmpty, supportTrimmed(merged["customerPhotoURL"]).isEmpty {
            merged["customerPhotoURL"] = customerPhotoURL
        }
        if !orderID.isEmpty, supportTrimmed(merged["orderId"]).isEmpty {
            merged["orderId"] = orderID
        }
        let thread = SupportThread(data: merged, documentID: resolvedThreadID, currentUID: staffUID)
        return Presentation(thread: thread, currentUID: staffUID, canManage: canManage)
    }

    private static func makeError(code: Int, key: String, fallback: String) -> NSError {
        NSError(
            domain: errorDomain,
            code: code,
            userInfo: [NSLocalizedDescriptionKey: Language.get(key, alter: fallback)]
        )
    }

    static func openCustomerChat(
        customerUID: String,
        customerName: String?,
        customerPhotoURL: String?,
        orderID: String?,
        requestID: String?,
        sourceScreen: String? = nil,
        completion: @escaping @MainActor (Result<Presentation, NSError>) -> Void
    ) {
        let cleanCustomerUID = customerUID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCustomerUID.isEmpty,
              cleanCustomerUID != SupportContract.officialSupportUserID else {
            completion(.failure(makeError(
                code: 400,
                key: "OrderSupport_Chat_CustomerUnavailable",
                fallback: Language.isRTL()
                    ? "يتعذر فتح المحادثة لعدم توفر معرّف حساب العميل في هذا الطلب."
                    : "Cannot start chat because no customer account ID is linked to this order."
            )))
            return
        }

        let cleanName = (customerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPhoto = (customerPhotoURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOrderID = (orderID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRequestID = (requestID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let proceedWithCapabilities: @MainActor (Bool, Bool, String) -> Void = { canView, canManage, staffUID in
            guard canView, !staffUID.isEmpty else {
                completion(.failure(makeError(
                    code: 403,
                    key: "OrderSupport_Chat_PermissionDenied",
                    fallback: Language.isRTL()
                        ? "لا يملك حساب الموظف صلاحية الوصول إلى محادثات دعم العملاء."
                        : "Your staff account does not have permission to access customer support chats."
                )))
                return
            }

            let threadID = canonicalCustomerThreadID(customerUID: cleanCustomerUID)

            func readExistingThreadOnly(requireManageHintWhenMissing: Bool, fallbackMessage: String? = nil, fallbackCode: Int = 404) {
                Firestore.firestore()
                    .collection(SupportContract.chatsCollection)
                    .document(threadID)
                    .getDocument { snapshot, readError in
                        let presentation: Presentation? = {
                            guard let snapshot, snapshot.exists else { return nil }
                            return buildPresentation(
                                from: snapshot.data() ?? [:],
                                resolvedThreadID: threadID,
                                customerUID: cleanCustomerUID,
                                customerName: cleanName,
                                customerPhotoURL: cleanPhoto,
                                orderID: cleanOrderID,
                                staffUID: staffUID,
                                canManage: canManage
                            )
                        }()
                        let readErrCode = (readError as NSError?)?.code
                        let readErrText = readError?.localizedDescription
                        Task { @MainActor in
                            if let presentation {
                                completion(.success(presentation))
                            } else if let fallbackMessage, !fallbackMessage.isEmpty {
                                completion(.failure(NSError(
                                    domain: errorDomain,
                                    code: fallbackCode,
                                    userInfo: [NSLocalizedDescriptionKey: fallbackMessage]
                                )))
                            } else if requireManageHintWhenMissing {
                                completion(.failure(makeError(
                                    code: 403,
                                    key: "OrderSupport_Chat_RequiresManagePermission",
                                    fallback: Language.isRTL()
                                        ? "لا توجد محادثة سابقة لهذا العميل. بدء محادثة جديدة يتطلب صلاحية إدارة الدعم (support.manage)."
                                        : "No prior conversation exists for this customer. Starting a new chat requires support.manage permission."
                                )))
                            } else if let readErrText, !readErrText.isEmpty {
                                completion(.failure(NSError(
                                    domain: errorDomain,
                                    code: readErrCode ?? 500,
                                    userInfo: [NSLocalizedDescriptionKey: readErrText]
                                )))
                            } else {
                                completion(.failure(makeError(
                                    code: 404,
                                    key: "OrderSupport_Chat_OpenFailed",
                                    fallback: Language.isRTL()
                                        ? "تعذر فتح المحادثة مع العميل. تحقق من الاتصال وحاول مرة أخرى."
                                        : "Could not open the customer chat. Check your connection and try again."
                                )))
                            }
                        }
                    }
            }

            guard canManage else {
                readExistingThreadOnly(requireManageHintWhenMissing: true)
                return
            }

            var payload: [String: Any] = [
                "action": "open_customer_thread",
                "customerId": cleanCustomerUID,
                "sourceApp": SupportContract.sourceApp,
                "sourcePlatform": SupportContract.sourcePlatform,
                "sourceScreen": sourceScreen ?? (cleanRequestID.isEmpty ? "order_details" : "order_support_request")
            ]
            if !cleanOrderID.isEmpty {
                payload["orderId"] = cleanOrderID
            }
            if !cleanRequestID.isEmpty {
                payload["requestId"] = cleanRequestID
            }

            let callable = Functions
                .functions(region: SupportContract.callableRegion)
                .httpsCallable(SupportContract.callableName)
            callable.timeoutInterval = SupportContract.callableTimeout
            callable.call(payload) { result, error in
                if let error {
                    let errCode = (error as NSError).code
                    let errText = error.localizedDescription
                    let unsupportedOnDeployedBackend = errText.lowercased().contains("unsupported support chat action")
                    Task { @MainActor in
                        let defaultText = Language.get(
                            "OrderSupport_Chat_OpenFailed",
                            alter: Language.isRTL()
                                ? "تعذر فتح المحادثة مع العميل. تحقق من الاتصال وحاول مرة أخرى."
                                : "Could not open the customer chat. Check your connection and try again."
                        )
                        let resolvedText = errText.isEmpty ? defaultText : errText
                        if unsupportedOnDeployedBackend {
                            readExistingThreadOnly(
                                requireManageHintWhenMissing: false,
                                fallbackMessage: defaultText,
                                fallbackCode: errCode
                            )
                        } else {
                            completion(.failure(NSError(
                                domain: errorDomain,
                                code: errCode,
                                userInfo: [NSLocalizedDescriptionKey: resolvedText]
                            )))
                        }
                    }
                    return
                }

                let response = result?.data as? [String: Any] ?? [:]
                let returnedThreadID = supportTrimmed(response["threadId"]).isEmpty
                    ? threadID
                    : supportTrimmed(response["threadId"])
                let responseConversationType = supportTrimmed(response["conversationType"]).isEmpty
                    ? "user_support"
                    : supportTrimmed(response["conversationType"])
                let responseStatus = supportTrimmed(response["supportStatus"]).isEmpty
                    ? "active"
                    : supportTrimmed(response["supportStatus"])
                let responseVersion = (response["supportLifecycleVersion"] as? NSNumber)?.intValue ?? 1
                let responseAssignedTo = supportTrimmed(response["assignedTo"])
                let responseAssignedName = supportTrimmed(response["assignedAgentName"])
                let responseCustomerName = supportTrimmed(response["customerName"])
                var fallbackData: [String: Any] = [
                    "customerId": cleanCustomerUID,
                    "conversationType": responseConversationType,
                    "supportStatus": responseStatus,
                    "supportLifecycleVersion": responseVersion,
                    "assignedTo": responseAssignedTo,
                    "assignedAgentName": responseAssignedName
                ]
                if let orderCard = response["orderCard"] as? [String: Any] {
                    fallbackData["activeOrderCard"] = orderCard
                }
                let fallbackPresentation = buildPresentation(
                    from: fallbackData,
                    resolvedThreadID: returnedThreadID,
                    customerUID: cleanCustomerUID,
                    customerName: responseCustomerName.isEmpty ? cleanName : responseCustomerName,
                    customerPhotoURL: cleanPhoto,
                    orderID: cleanOrderID,
                    staffUID: staffUID,
                    canManage: canManage
                )

                Firestore.firestore()
                    .collection(SupportContract.chatsCollection)
                    .document(returnedThreadID)
                    .getDocument { snapshot, _ in
                        let resolvedPresentation: Presentation = {
                            guard let snapshot, snapshot.exists else { return fallbackPresentation }
                            var combined = snapshot.data() ?? [:]
                            combined["customerId"] = cleanCustomerUID
                            combined["conversationType"] = responseConversationType
                            combined["supportStatus"] = responseStatus
                            combined["supportLifecycleVersion"] = responseVersion
                            if !responseAssignedTo.isEmpty {
                                combined["assignedTo"] = responseAssignedTo
                            }
                            if !responseAssignedName.isEmpty {
                                combined["assignedAgentName"] = responseAssignedName
                            }
                            return buildPresentation(
                                from: combined,
                                resolvedThreadID: returnedThreadID,
                                customerUID: cleanCustomerUID,
                                customerName: responseCustomerName.isEmpty ? cleanName : responseCustomerName,
                                customerPhotoURL: cleanPhoto,
                                orderID: cleanOrderID,
                                staffUID: staffUID,
                                canManage: canManage
                            )
                        }()
                        Task { @MainActor in
                            completion(.success(resolvedPresentation))
                        }
                    }
            }
        }

        let current = currentStaffCapabilities()
        if !current.staffUID.isEmpty {
            proceedWithCapabilities(current.canView, current.canManage, current.staffUID)
            return
        }

        PPStaffAuth.shared().refreshCurrentStaff { doc, _ in
            let isActive = doc?.isActive() ?? false
            let isAdmin = doc?.isAdmin() ?? false
            let canManage = isActive && (isAdmin || (doc?.hasPermission(kStaffPermSupportManage) ?? false))
            let canView = isActive && (canManage || (doc?.hasAnyPermission([kStaffPermSupportView, kStaffPermSupportManage]) ?? false))
            let authUID = Auth.auth().currentUser?.uid ?? ""
            let uid = authUID.isEmpty ? (doc?.uid ?? "") : authUID
            Task { @MainActor in
                proceedWithCapabilities(canView, canManage, uid)
            }
        }
    }
}
