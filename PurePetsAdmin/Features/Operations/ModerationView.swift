//  ModerationView.swift
//  PurePetsAdmin

import SwiftUI
import UIKit
import CryptoKit
import FirebaseFirestore
import FirebaseAuth
import FirebaseFunctions

// MARK: - Enums & Types

enum ModerationStreamType: Int, CaseIterable, Identifiable {
    case content = 0
    case chatReports = 1

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .content:
            return mc("Listings")
        case .chatReports:
            return mc("Chats")
        }
    }

}

enum ModerationContentFilter: String, CaseIterable, Identifiable {
    case all
    case flagged
    case pending
    case petAds
    case adoptions
    case services

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return mc("All")
        case .flagged: return mc("Flagged")
        case .pending: return mc("Publication")
        case .petAds: return mc("PetAds")
        case .adoptions: return mc("Adoptions")
        case .services: return mc("Services")
        }
    }
}

enum ModerationChatFilter: String, CaseIterable, Identifiable {
    case all
    case urgent
    case pending
    case resolved
    case dismissed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return mc("All")
        case .urgent: return mc("Risk")
        case .pending: return mc("Pending")
        case .resolved: return mc("Resolved")
        case .dismissed: return mc("Dismissed")
        }
    }
}

// MARK: - Content Item Model

struct AdminContentItem: Identifiable, Hashable, Sendable {
    enum SourceKind: String, Sendable {
        case petAd = "pet_ads"
        case adoption = "adopt_pets"
        case service = "serviceOffers"
        case accessory = "petAccessories"

        var label: String {
            switch self {
            case .petAd: return mc("PetAd")
            case .adoption: return mc("Adoption")
            case .service: return mc("Service")
            case .accessory: return mc("Product")
            }
        }

        var icon: String {
            switch self {
            case .petAd: return "pawprint.fill"
            case .adoption: return "heart.fill"
            case .service: return "cross.case.fill"
            case .accessory: return "bag.fill"
            }
        }

    }

    let id: String
    let collectionName: String
    let sourceKind: SourceKind
    var title: String
    var descriptionText: String
    var price: Double?
    var ownerID: String
    let status: String
    let reportReason: String?
    var images: [String]
    let createdAt: Date
    var reports: [Complaint] = []
    var listingVersion = "unversioned"

    struct Complaint: Identifiable, Hashable, Sendable {
        let id: String
        let reporterUID: String
        let reason: String
        let submitted: Date
        let escalated: Bool
        let title: String
    }

    var key: String { "\(collectionName)/\(id)" }
    var reportCount: Int { reports.count }
    var isFlagged: Bool { !reports.isEmpty || status == "flagged" || status == "reported" }
    var localizedStatus: String { mc(reports.isEmpty ? (isFlagged ? "Flagged" : "Publication") : "Reported") }
    var activity: Date { reports.first?.submitted ?? createdAt }
    var contentType: String {
        switch sourceKind {
        case .petAd: return "pet_ad"
        case .adoption: return "adopt_pet"
        case .service: return "service_offer"
        case .accessory: return "pet_accessory"
        }
    }

    static func listing(_ doc: DocumentSnapshot) -> Self? {
        let collection = doc.reference.parent.collectionID
        guard let data = doc.data(), let kind = SourceKind(rawValue: collection) else { return nil }
        if kind == .petAd {
            guard data["isFromCatalog"] as? Bool != true,
                  firstText(data, ["sourceAccessoryId", "catalogItemId", "inventoryUnitId", "sourceUnitId"]).isEmpty,
                  data["inventoryProjectionVersion"] == nil,
                  !["ad_live_", "ad_unit_", "live_pet_"].contains(where: { doc.documentID.hasPrefix($0) })
            else { return nil }
        }
        let status = firstText(data, ["status"]).lowercased()
        let queue = firstText(data, ["moderationQueueState"])
        let cleared = queue == "cleared" || queue == "actioned"
        return Self(
            id: doc.documentID, collectionName: collection, sourceKind: kind,
            title: firstText(data, ["adTitle", "title", "name", "serviceName", "petName", "breed"]),
            descriptionText: firstText(data, ["desc", "description", "details"]),
            price: ((data["price"] ?? data["adPrice"]) as? NSNumber)?.doubleValue,
            ownerID: firstText(data, kind == .service
                ? ["serviceOwnerID", "serviceOwnerId", "ownerID", "ownerId", "userID", "userId", "uid"]
                : ["ownerID", "ownerId", "userID", "userId", "uid"]),
            status: cleared && status != "pending_review" ? "" : status,
            reportReason: data["reportReason"] as? String,
            images: media(data), createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? .distantPast,
            listingVersion: (data["updatedAt"] as? Timestamp).map { "\($0.seconds)/\($0.nanoseconds)" } ?? "unversioned"
        )
    }

    static func reported(_ doc: QueryDocumentSnapshot) -> Self? {
        let data = doc.data()
        let id = firstText(data, ["contentId"])
        guard !id.isEmpty, !id.contains("/") else { return nil }
        let kind: SourceKind
        switch data["contentType"] as? String {
        case "pet_ad": kind = .petAd
        case "service_offer": kind = .service
        case "pet_accessory": kind = .accessory
        case "adopt_pet": kind = .adoption
        default: return nil
        }
        let collection = firstText(data, ["collection"])
        guard collection.isEmpty || collection == kind.rawValue else { return nil }
        let snapshot = data["contentSnapshot"] as? [String: Any] ?? [:]
        let reason = firstText(data, ["reasonCode", "reason"])
        let keys = ["scam_fraud": "Fraud", "inappropriate_content": "Inappropriate",
                    "wrong_category": "Category", "spam": "Spam", "other": "Other"]
        let label = keys[reason].map { mc($0) } ?? reason
        let raw = firstText(data, ["reason"])
        let note = firstText(data, ["details"])
        let original = raw != reason && raw != note && raw != label ? raw : ""
        let description = [label, original, note].filter { !$0.isEmpty }.joined(separator: " · ")
        let submitted = (data["createdAt"] as? Timestamp)?.dateValue() ?? .distantPast
        let complaint = Complaint(id: doc.documentID, reporterUID: firstText(data, ["reporterUid", "reporterId", "reporterUID"]),
                                  reason: description.isEmpty ? mc("NoReason") : description,
                                  submitted: submitted, escalated: data["escalated"] as? Bool == true || data["severity"] as? String == "high",
                                  title: firstText(snapshot, ["title"]))
        return Self(id: id, collectionName: kind.rawValue, sourceKind: kind,
                    title: firstText(snapshot, ["title"]), descriptionText: "",
                    price: (snapshot["price"] as? NSNumber)?.doubleValue,
                    ownerID: firstText(data, ["reportedOwnerUid"]), status: "reported",
                    reportReason: nil, images: media(snapshot), createdAt: .distantPast, reports: [complaint])
    }

    mutating func fillMissing(from other: Self) {
        guard key == other.key else { return }
        if title.isEmpty { title = other.title }
        if ownerID.isEmpty { ownerID = other.ownerID }
        if price == nil { price = other.price }
        if images.isEmpty { images = other.images }
        if descriptionText.isEmpty { descriptionText = other.descriptionText }
    }

    private static func media(_ data: [String: Any]) -> [String] {
        var images: [String] = []
        for key in ["imageItems", "mediaItems", "imageURLs", "adImages", "images", "photos", "photoURLs"] {
            for value in data[key] as? [Any] ?? [] {
                let media = value as? [String: Any] ?? [:]
                let video = firstText(media, ["media_type", "mediaType", "type"]).lowercased().contains("video")
                let keys = video ? ["thumbnailURL", "thumbnailUrl"] : ["url", "imageURL", "imageUrl", "thumbnailURL", "thumbnailUrl"]
                let path = (value as? String) ?? firstText(media, keys)
                if !path.isEmpty && !images.contains(path) { images.append(path) }
            }
        }
        if images.isEmpty {
            let path = firstText(data, ["image", "imageUrl", "imageURL", "mainImage", "thumbnailUrl"])
            if !path.isEmpty { images.append(path) }
        }
        return images
    }
}

private func firstText(_ data: [String: Any], _ keys: [String]) -> String {
    for key in keys {
        if let value = data[key] as? String {
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
    }
    return ""
}

private func mc(_ key: String) -> String {
    Language.get("ModerationCase_" + key, alter: nil)
}

private func caseCounter(_ current: Int, _ maximum: Int) -> String {
    let locale = Locale(identifier: Language.currentLanguageCode())
    return String(format: mc("Counter"), current.formatted(.number.locale(locale)), maximum.formatted(.number.locale(locale)))
}

private func caseDate(_ date: Date) -> String {
    guard date != .distantPast else { return mc("NoDate") }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: Language.currentLanguageCode())
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    return formatter.string(from: date)
}

struct AdminChatReportItem: Identifiable, Hashable, Sendable {
    let id: String
    let reporterUID: String
    let reportedUserUID: String
    let reason: String
    var status: String
    let chatID: String
    let createdAt: Date
    var key: String { "ChatReports/" + id }
    var isPending: Bool { status == "pending" }
    var isResolved: Bool { status == "resolved" }
    var isDismissed: Bool { status == "dismissed" }
    var localizedStatus: String {
        if isResolved { return mc("Resolved") }
        if isDismissed { return mc("Dismissed") }
        return mc(isPending ? "Pending" : "Unknown")
    }

    // A search hint only. Keyword matches must never set server severity.
    var isUrgent: Bool {
        let words = ["احتيال", "إساءة", "تهديد", "اساء", "سرقة", "تعذيب", "fraud", "scam", "threat"]
        return isPending && words.contains { reason.localizedCaseInsensitiveContains($0) }
    }

    init(_ doc: QueryDocumentSnapshot) {
        let data = doc.data()
        id = doc.documentID
        reporterUID = firstText(data, ["reporterUID", "reporterId", "reporterUid"])
        reportedUserUID = firstText(data, ["reportedUserUID", "reportedUserId", "reportedUserUid"])
        let main = firstText(data, ["reason"])
        let note = firstText(data, ["details"])
        reason = main.isEmpty ? note : (note.isEmpty || note == main ? main : main + "\n" + note)
        let current = firstText(data, ["status"]).lowercased()
        status = current.isEmpty ? "pending" : current
        chatID = firstText(data, ["chatID", "threadId"])
        createdAt = (data["createdAt"] as? Timestamp)?.dateValue() ?? .distantPast
    }
}

private enum CaseProgress: Equatable, Sendable {
    case saving
    case confirmed(String)
    case check(String)

    static func receipt(_ value: Any?, error: Error?, file: ModerationFile, decision: CaseDecision) -> Self {
        if let error = error as NSError? {
            guard error.domain == FunctionsErrorDomain else { return .check(mc("NotConfirmed")) }
            switch error.code {
            case FunctionsErrorCode.unauthenticated.rawValue:
                return .check(mc("DecisionSession"))
            case FunctionsErrorCode.permissionDenied.rawValue:
                return .check(mc("DecisionDenied"))
            case FunctionsErrorCode.aborted.rawValue, FunctionsErrorCode.failedPrecondition.rawValue,
                 FunctionsErrorCode.notFound.rawValue:
                return .check(mc("Changed"))
            default: return .check(mc("NotConfirmed"))
            }
        }
        guard let data = value as? [String: Any], let ok = data["ok"] as? NSNumber,
              CFGetTypeID(ok) == CFBooleanGetTypeID(), ok.boolValue else { return .check(mc("NotConfirmed")) }
        switch file {
        case .chat(let report):
            guard data["reportId"] as? String == report.id, data["status"] as? String == decision.rawValue,
                  let unchanged = data["unchanged"] as? Bool else { return .check(mc("NotConfirmed")) }
            if unchanged { return .confirmed(mc("AlreadyRecorded")) }
        case .listing(let item):
            guard data["contentId"] as? String == item.id, data["contentType"] as? String == item.contentType,
                  data["action"] as? String == decision.rawValue,
                  data["closedReportsCount"] as? Int == item.reportCount else { return .check(mc("NotConfirmed")) }
        }
        return .confirmed(decision.receipt)
    }
}

private enum QueueSource: String, CaseIterable {
    case ads = "pet_ads", services = "serviceOffers", complaints = "contentReports", chats = "ChatReports"

    var label: String {
        switch self {
        case .ads: return mc("PetAds")
        case .services: return mc("Services")
        case .complaints: return mc("Reports")
        case .chats: return mc("Chats")
        }
    }
}

private enum QueueRead: Equatable { case waiting, cached, ready, denied, failed }

private enum ModerationFile: Hashable, Sendable {
    case listing(AdminContentItem)
    case chat(AdminChatReportItem)

    var key: String {
        switch self {
        case .listing(let item): return item.key
        case .chat(let report): return report.key
        }
    }
}


// MARK: - Inbox and individual decision lifetimes

// Owned exclusively by the main-actor inbox. The final reference also
// cleans up observers if the hosting controller is removed without disappearing.
private final class ModerationSubscriptions {
    var queries: [any ListenerRegistration] = []
    var auth: AuthStateDidChangeListenerHandle?

    deinit {
        queries.forEach { $0.remove() }
        if let auth { Auth.auth().removeStateDidChangeListener(auth) }
    }
}

@MainActor
private final class AdminModerationViewModel: ObservableObject {
    @Published var selectedStream = ModerationStreamType.content
    @Published var contentFilter = ModerationContentFilter.all
    @Published var chatFilter = ModerationChatFilter.pending
    @Published var contentSearch = ""
    @Published var chatSearch = ""
    @Published private(set) var contentItems: [AdminContentItem] = []
    @Published private(set) var chatReports: [AdminChatReportItem] = []
    @Published private(set) var reads: [QueueSource: QueueRead] = [:]
    @Published private(set) var canManage = false
    @Published private(set) var role: QueueRead = .waiting
    @Published private(set) var reviewRevision = 0
    @Published private(set) var notificationUnavailable = false
    @Published private var progress: [ModerationFile: CaseProgress] = [:]
    @Published var file: ModerationFile?
    @Published var showStandardsSheet = false
    @Published var selectedLightboxURL: String?
    @Published var drafts: [ModerationFile: String] = [:]
    @Published var presets: [ModerationFile: String] = [:]

    private var sources: [QueueSource: [AdminContentItem]] = [:]
    private var generation = 0
    private var userID: String?
    private var hasPetAccess = false
    private var hasServiceAccess = false
    private var hasIncompleteRows = false
    private var confirmedChat: [String: String] = [:]
    private var confirmedFiles: [String: AdminContentItem] = [:]
    private var activeOperations: [String: UUID] = [:]
    private let subscriptions = ModerationSubscriptions()
    private var notification: PPAdminNotificationContext?
    private var consumedNotification = false

    func startListening(notification: PPAdminNotificationContext?) {
        guard subscriptions.auth == nil else { return }
        self.notification = notification
        if notification?.moderationReportType == "chat_report", !consumedNotification {
            selectedStream = .chatReports
        }
        subscriptions.auth = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            let id = user?.uid
            DispatchQueue.main.async {
                guard let self, self.subscriptions.auth != nil else { return }
                if self.userID != id || self.reads.isEmpty { self.refresh() }
            }
        }
    }

    func stopListening() {
        if let auth = subscriptions.auth { Auth.auth().removeStateDidChangeListener(auth) }
        subscriptions.auth = nil
        cancelQueries()
        reads = [:]
    }

    private func cancelQueries() {
        generation += 1
        subscriptions.queries.forEach { $0.remove() }
        subscriptions.queries.removeAll()
    }

    private func clearCases() {
        file = nil
        selectedLightboxURL = nil
        chatReports = []
        contentItems = []
        sources.removeAll()
        progress.removeAll()
        confirmedChat.removeAll()
        confirmedFiles.removeAll()
        activeOperations.removeAll()
        drafts.removeAll()
        presets.removeAll()
        contentSearch = ""
        chatSearch = ""
        canManage = false
        hasIncompleteRows = false
    }

    func refresh() {
        guard subscriptions.auth != nil else { return }
        cancelQueries()
        let epoch = generation
        let current = Auth.auth().currentUser?.uid
        if current != userID { clearCases() }
        userID = current
        reads = [:]
        role = .waiting
        guard let uid = current, notification?.isCurrent != false,
              notification == nil || notification?.targetUID == uid else { role = .denied; clearCases(); return }
        PPStaffAuth.shared().refreshCurrentStaff { [weak self] staff, error in
            // Only pass value snapshots of the staff projection to the UI.
            let failed = error != nil
            func hasGlobalPermission(_ permission: String) -> Bool {
                guard let staff, staff.hasPermission(permission) else { return false }
                return staff.authorizationMode == "enforced"
                    ? staff.authorizationGlobalPermissions.contains(permission)
                    : staff.hasGlobalScope()
            }
            let manages = hasGlobalPermission(kStaffPermModerationManage)
            let globalViewer = hasGlobalPermission(kStaffPermModerationView)
            let allowed = !failed && staff?.uid == uid && staff?.isActive() == true && (manages || globalViewer)
            let notificationAccess = hasGlobalPermission(kStaffPermNotificationsView)
            let petAccess = staff?.hasAnyPermission([kStaffPermSupportView, kStaffPermSupportManage,
                kStaffPermUsersView, kStaffPermCategoriesManage, kStaffPermBannersManage, kStaffPermStockManage]) == true
            let serviceAccess = staff?.hasPermission(kStaffPermServicesManage) == true
            DispatchQueue.main.async {
                guard let self, epoch == self.generation, Auth.auth().currentUser?.uid == uid else { return }
                let canOpenAlert = self.notification == nil || (self.notification?.isCurrent == true &&
                    notificationAccess && (manages ||
                        (self.notification?.moderationReportType == "content_report" && globalViewer)))
                guard allowed && canOpenAlert else {
                    self.clearCases()
                    self.role = failed ? .failed : .denied
                    return
                }
                if (self.canManage && !manages) || (self.hasPetAccess && !petAccess) ||
                    (self.hasServiceAccess && !serviceAccess) {
                    self.clearCases()
                }
                // Global authority for report and listing decisions is rechecked inside the callable.
                self.canManage = manages
                self.hasPetAccess = petAccess
                self.hasServiceAccess = serviceAccess
                self.role = .ready
                self.reviewRevision += 1
                self.subscribe(uid: uid, epoch: epoch)
            }
        }
    }

    private func subscribe(uid: String, epoch: Int) {
        let db = Firestore.firestore()
        for source in QueueSource.allCases {
            let query: Query
            let collection = db.collection(source.rawValue)
            switch source {
            case .ads, .services:
                query = collection.whereField("status", in: ["pending_review", "reported", "flagged"])
            case .complaints:
                query = collection.whereField("status", isEqualTo: "pending")
            case .chats:
                // Chat reports are restricted to moderation managers by Firestore rules.
                guard canManage else { reads[source] = .denied; continue }
                query = collection.order(by: "createdAt", descending: true)
            }
            reads[source] = .waiting
            let registration = query.addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
                DispatchQueue.main.async {
                    guard let self, self.generation == epoch, self.userID == uid,
                          Auth.auth().currentUser?.uid == uid else { return }
                    guard error == nil, let snapshot else {
                        self.reads[source] = (error as NSError?)?.code == 7 ? .denied : .failed
                        if source == .chats {
                            self.chatReports = []
                            if case .chat? = self.file { self.file = nil }
                        } else {
                            self.sources[source] = []
                            self.mergeContent()
                            if case .listing(let item)? = self.file, self.reads[source] == .denied,
                               source == .complaints || (source.rawValue == item.collectionName && item.reports.isEmpty) {
                                self.file = nil
                                self.selectedLightboxURL = nil
                            }
                        }
                        self.resolveNotificationIfReady()
                        return
                    }
                    // Do not display a previous staff member's cached private queue.
                    guard !snapshot.metadata.isFromCache, !snapshot.metadata.hasPendingWrites else {
                        self.reads[source] = .cached
                        return
                    }
                    self.reads[source] = .ready
                    self.receive(snapshot.documents, from: source)
                    self.resolveNotificationIfReady()
                }
            }
            subscriptions.queries.append(registration)
        }
    }

    // A notification never supplies an evidence path. Match only a fresh,
    // authorized queue entry and never default to the first case in the list.
    private func resolveNotificationIfReady() {
        guard !consumedNotification, let notification, notification.isCurrent,
              notification.targetUID == userID, role == .ready else { return }
        let kind = notification.moderationReportType
        func matches(_ id: String) -> Bool {
            let bytes = Data((kind + "\n" + id).utf8)
            return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == notification.moderationReportRef
        }
        let destination: ModerationFile?
        switch kind {
        case "chat_report":
            guard reads[.chats] == .ready else { return }
            destination = chatReports.first {
                $0.isPending && $0.reporterUID != userID && $0.reportedUserUID != userID && matches($0.id)
            }.map(ModerationFile.chat)
        case "content_report":
            guard reads[.complaints] == .ready else { return }
            let item = contentItems.first { item in
                item.ownerID != userID && !item.reports.contains { $0.reporterUID == userID } &&
                    item.reports.contains { matches($0.id) }
            }
            if let item, let source = QueueSource(rawValue: item.collectionName), reads[source] == .waiting { return }
            destination = item.map(ModerationFile.listing)
        default: return
        }
        consumedNotification = true
        guard let destination else {
            notificationUnavailable = true
            UIAccessibility.post(notification: .announcement, argument: mc("NotificationUnavailable"))
            return
        }
        guard file == nil else { return }
        selectedStream = kind == "chat_report" ? .chatReports : .content
        file = destination
        notification.acknowledgeIfCurrent()
    }

    private func receive(_ documents: [QueryDocumentSnapshot], from source: QueueSource) {
        switch source {
        case .chats:
            chatReports = documents.map { doc in
                var report = AdminChatReportItem(doc)
                if let status = confirmedChat[report.key], report.isPending { report.status = status }
                return report
            }
        case .complaints:
            let reports = documents.compactMap(AdminContentItem.reported)
            hasIncompleteRows = reports.count != documents.count
            sources[source] = reports
            mergeContent()
        case .ads, .services:
            sources[source] = documents.compactMap { AdminContentItem.listing($0) }
                .filter { !$0.status.isEmpty }
            mergeContent()
        }
    }

    private func mergeContent() {
        // Historical reportCount and rejectionReason are neither pending evidence nor severity.
        // The retired adopt_pets collection is never queried directly.
        var grouped: [String: AdminContentItem] = [:]
        for item in (sources[.ads] ?? []) + (sources[.services] ?? []) { grouped[item.key] = item }
        let complaints = (sources[.complaints] ?? []).sorted {
            if $0.activity != $1.activity { return $0.activity > $1.activity }
            return ($0.reports.first?.id ?? "") < ($1.reports.first?.id ?? "")
        }
        for report in complaints {
            var item = grouped[report.key] ?? report
            if grouped[report.key] != nil {
                item.fillMissing(from: report)
                item.reports.append(contentsOf: report.reports)
            }
            grouped[item.key] = item
        }
        contentItems = grouped.values.sorted { a, b in
            let aHigh = a.reports.contains { $0.escalated }
            let bHigh = b.reports.contains { $0.escalated }
            if aHigh != bHigh { return aHigh }
            return a.activity == b.activity ? a.key < b.key : a.activity > b.activity
        }
    }

    var currentSources: [QueueSource] {
        selectedStream == .content ? [.complaints, .ads, .services] : [.chats]
    }
    var unavailable: [QueueSource] {
        currentSources.filter { reads[$0] == .failed || reads[$0] == .denied }
    }
    var partial: Bool { selectedStream == .content && hasIncompleteRows }
    var waiting: Bool { currentSources.contains { reads[$0] == .waiting || reads[$0] == nil } }
    var cached: Bool { currentSources.contains { reads[$0] == .cached } }

    func count(_ stream: ModerationStreamType) -> Int? {
        if stream == .chatReports {
            return reads[.chats] == .ready ? chatReports.filter(\.isPending).count : nil
        }
        guard reads[.ads] == .ready, reads[.services] == .ready,
              reads[.complaints] == .ready, !hasIncompleteRows else { return nil }
        return contentItems.filter { confirmedFiles[$0.key] != $0 }.count
    }

    func mayDecide(_ file: ModerationFile) -> Bool {
        guard canManage, role == .ready, userID != nil,
              notification?.isCurrent != false, Auth.auth().currentUser?.uid == userID else { return false }
        switch file {
        case .chat(let report):
            return reads[.chats] == .ready && report.isPending && report.reporterUID != userID && report.reportedUserUID != userID &&
                chatReports.contains(report) && confirmedChat[report.key] == nil
        case .listing(let item):
            guard reads[.complaints] == .ready, contentItems.contains(item),
                  confirmedFiles[item.key] != item else { return false }
            if !item.reports.isEmpty {
                return item.reportCount <= 100 && item.ownerID != userID && !item.reports.contains { $0.reporterUID == userID }
            }
            guard !item.ownerID.isEmpty, item.ownerID != userID else { return false }
            switch item.sourceKind {
            case .petAd: return hasPetAccess && reads[.ads] == .ready
            case .service: return hasServiceAccess && reads[.services] == .ready
            default: return false
            }
        }
    }

    func unavailableReason(_ file: ModerationFile) -> String {
        guard canManage else { return mc("ReadOnly") }
        if case .chat(let report) = file, report.reporterUID == userID || report.reportedUserUID == userID {
            return mc("OwnCase")
        }
        if case .listing(let item) = file {
            if item.ownerID == userID || item.reports.contains(where: { $0.reporterUID == userID }) { return mc("OwnCase") }
            if item.reportCount > 100 { return mc("TooMany") }
            if item.reports.isEmpty && (item.sourceKind == .petAd ? !hasPetAccess : !hasServiceAccess) {
                return mc("NeedsAccess")
            }
        }
        return mc(cached ? "OfflineCase" : "Changed")
    }

    var hasFilters: Bool {
        selectedStream == .content ? !contentSearch.isEmpty || contentFilter != .all :
            !chatSearch.isEmpty || chatFilter != .all
    }

    func clearFilters() {
        if selectedStream == .content { contentSearch = ""; contentFilter = .all }
        else { chatSearch = ""; chatFilter = .all }
    }

    var filteredContentItems: [AdminContentItem] {
        let text = contentSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return contentItems.filter { item in
            guard confirmedFiles[item.key] != item else { return false }
            let fields = [item.id, item.title, item.ownerID, item.descriptionText, item.reportReason ?? ""]
            guard text.isEmpty || fields.contains(where: { $0.localizedCaseInsensitiveContains(text) })
                    || item.reports.contains(where: { $0.reason.localizedCaseInsensitiveContains(text) || $0.id.localizedCaseInsensitiveContains(text) })
            else { return false }
            switch contentFilter {
            case .all: return true
            case .flagged: return item.isFlagged
            case .pending: return item.reports.isEmpty && item.status == "pending_review"
            case .petAds: return item.sourceKind == .petAd
            case .adoptions: return item.sourceKind == .adoption
            case .services: return item.sourceKind == .service
            }
        }
    }

    var filteredChatReports: [AdminChatReportItem] {
        let text = chatSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return chatReports.filter { report in
            let fields = [report.id, report.reason, report.reporterUID, report.reportedUserUID, report.chatID]
            guard text.isEmpty || fields.contains(where: { $0.localizedCaseInsensitiveContains(text) }) else { return false }
            switch chatFilter {
            case .all: return true
            case .urgent: return report.isUrgent
            case .pending: return report.isPending
            case .resolved: return report.isResolved
            case .dismissed: return report.isDismissed
            }
        }
    }


    func result(for file: ModerationFile) -> CaseProgress? {
        if activeOperations[file.key] != nil { return .saving }
        return progress[file]
    }

    func checkStatus(_ file: ModerationFile) {
        if case .check? = progress[file] { progress[file] = nil }
        refresh()
    }

    func submit(_ file: ModerationFile, _ decision: CaseDecision, note: String = "",
                reviewedListing: AdminContentItem? = nil) {
        let key = file.key
        let reason = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard self.file == file, let uid = userID, mayDecide(file), activeOperations[key] == nil,
              result(for: file) == nil, !decision.needsReason || (!reason.isEmpty && reason.utf16.count <= 600)
        else { return }
        let payload: [String: Any]
        let command: String
        switch file {
        case .chat(let report):
            guard decision == .resolve || decision == .dismissChat else { return }
            command = "chatReportCommand"
            payload = ["reportId": report.id, "status": decision.rawValue]
        case .listing(let item):
            if item.reports.isEmpty {
                guard decision == .approve || decision == .reject else { return }
            } else {
                guard decision == .dismissReports || (decision == .remove && (item.sourceKind == .petAd || item.sourceKind == .service)) else { return }
            }
            // Existing reports use the same staff-authorized complaint command
            // as Admin Android. Publication stays on the dedicated callable.
            command = item.reports.isEmpty ? "moderateContentReport" : "submitContentReport"
            var attributes: [String: Any] = [
                "contentId": item.id, "contentType": item.contentType, "action": decision.rawValue,
                "note": reason, "expectedReportIds": item.reports.map(\.id),
                "expectedStatus": item.reports.isEmpty ? item.status : "pending"
            ]
            if !item.reports.isEmpty { attributes["mode"] = "moderate" }
            if decision != .dismissReports {
                let reviewed = item.reports.isEmpty ? item : reviewedListing
                guard let reviewed, reviewed.key == item.key, reviewed.ownerID == item.ownerID,
                      !reviewed.ownerID.isEmpty else { return }
                attributes["expectedOwnerUid"] = reviewed.ownerID
                attributes["expectedUpdatedAt"] = reviewed.listingVersion
            }
            payload = attributes
        }
        let operation = UUID()
        activeOperations[key] = operation
        progress[file] = .saving
        let functions = Functions.functions(region: "us-central1")
        functions.httpsCallable(command).call(payload) { [weak self] result, error in
            let receipt = CaseProgress.receipt(result?.data, error: error, file: file, decision: decision)
            DispatchQueue.main.async {
                guard let self, self.userID == uid, Auth.auth().currentUser?.uid == uid,
                      self.activeOperations[key] == operation else { return }
                self.activeOperations[key] = nil
                let feedback: String
                switch receipt {
                case .confirmed(let message):
                    self.applyReceipt(for: file, decision: decision)
                    self.drafts[file] = nil
                    self.presets[file] = nil
                    feedback = message
                case .check(let message): feedback = message
                case .saving: return
                }
                self.progress[file] = receipt
                if self.file == file { UIAccessibility.post(notification: .announcement, argument: feedback) }
            }
        }
    }

    private func applyReceipt(for file: ModerationFile, decision: CaseDecision) {
        switch file {
        case .chat(let report):
            confirmedChat[file.key] = decision.rawValue
            if let index = chatReports.firstIndex(where: { $0.key == file.key }) {
                chatReports[index].status = decision.rawValue
            }
        case .listing(let item):
            confirmedFiles[file.key] = item
        }
    }
}

private enum CaseDecision: String, Identifiable, Sendable {
    case resolve = "resolved", dismissChat = "dismissed", dismissReports = "dismiss_report"
    case remove = "remove_listing", approve = "approve_publication", reject = "reject_publication"
    var id: String { rawValue }
    var needsReason: Bool { self == .remove || self == .reject }

    func title(_ file: ModerationFile) -> String {
        switch self {
        case .resolve: return mc("Resolve")
        case .dismissChat: return mc("CloseChat")
        case .dismissReports: return mc("DismissReports")
        case .approve: return mc("Approve")
        case .reject: return mc("Reject")
        case .remove:
            if case .listing(let item) = file, item.sourceKind == .service { return mc("RejectService") }
            return mc("Remove")
        }
    }

    var receipt: String {
        switch self {
        case .resolve: return mc("Resolved")
        case .dismissChat: return mc("Dismissed")
        case .dismissReports: return mc("ReportsClosed")
        case .remove: return mc("ReportedRejected")
        case .approve: return mc("Approved")
        case .reject: return mc("Rejected")
        }
    }
}


// MARK: - Review inbox

struct AdminModerationView: View {
    var onDismiss: (() -> Void)? = nil
    private let notification: PPAdminNotificationContext?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @StateObject private var viewModel = AdminModerationViewModel()

    init(notification: PPAdminNotificationContext? = nil, onDismiss: (() -> Void)? = nil) {
        self.notification = notification
        self.onDismiss = onDismiss
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AdminSovereignNavigationBar(title: mc("Inbox"), statusDotColor: nil, customTopSpacing: 0, onBack: {
                    if let onDismiss { onDismiss() } else { dismiss() }
                }) {
                    HStack(spacing: 6) {
                        AdminSquircleActionButton(systemImage: "book.closed", accessibilityLabel: mc("Guidelines")) {
                            viewModel.showStandardsSheet = true
                        }
                        AdminSquircleActionButton(systemImage: "arrow.clockwise", accessibilityLabel: mc("Refresh")) {
                            viewModel.refresh()
                        }
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch viewModel.role {
                        case .ready:
                            selector
                            if viewModel.notificationUnavailable {
                                message(mc("NotificationUnavailable"), symbol: "tray")
                            }
                            if !viewModel.canManage { message(mc("ReadOnly"), symbol: "eye") }
                            tools
                            queue
                        case .waiting: loading
                        case .denied: notice(mc("Denied"), symbol: "lock")
                        case .failed, .cached: notice(mc("Failed"), symbol: "wifi.exclamationmark")
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable { [viewModel] in await viewModel.refresh() }
            }
            .foregroundStyle(AdminSurface.primaryText)
            .background(AdminSurface.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $viewModel.file) { file in
                switch file {
                case .listing(let item):
                    AdminModerationDossierSheet(original: item, viewModel: viewModel, onBack: { viewModel.file = nil })
                case .chat(let report):
                    AdminChatReportDossierSheet(report: report, viewModel: viewModel)
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .sheet(isPresented: $viewModel.showStandardsSheet) { ModerationStandardsSheet() }
        .fullScreenCover(item: Binding(
            get: { viewModel.selectedLightboxURL.map { LightboxMediaItem(url: $0) } },
            set: { viewModel.selectedLightboxURL = $0?.url }
        )) { item in
            ModerationLightboxView(imageURL: item.url) { viewModel.selectedLightboxURL = nil }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .environment(\.locale, Locale(identifier: Language.currentLanguageCode()))
        .onAppear { viewModel.startListening(notification: notification) }
        .onDisappear { viewModel.stopListening() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { viewModel.refresh() }
        }
    }

    private var selector: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            ForEach(ModerationStreamType.allCases) { stream in
                let active = viewModel.selectedStream == stream
                let count = viewModel.count(stream)
                Button {
                    viewModel.selectedStream = stream
                } label: {
                    HStack(spacing: 6) {
                        Text(stream.title).font(AdminType.headline).fixedSize(horizontal: false, vertical: true)
                        if let count {
                            Text(count.formatted()).font(AdminType.subheadlineBold).monospacedDigit()
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(AdminSurface.primarySoft, in: Capsule())
                        }
                    }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(active ? AdminSurface.primary : AdminSurface.secondaryText)
                    .background(active ? AdminSurface.surface : Color.clear, in: RoundedRectangle(cornerRadius: 13))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(stream.title)
                .accessibilityValue(count.map { mc("Open") + " " + $0.formatted() } ?? mc("NoCount"))
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(4)
        .background(AdminSurface.hairline.opacity(0.5), in: RoundedRectangle(cornerRadius: 17))
    }

    private var tools: some View {
        let content = viewModel.selectedStream == .content
        let search = content ? $viewModel.contentSearch : $viewModel.chatSearch
        let filter = content ? viewModel.contentFilter.title : viewModel.chatFilter.title
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField(mc("Search"), text: search)
                    .font(AdminType.body).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .foregroundStyle(AdminSurface.primaryText)
                if !search.wrappedValue.isEmpty {
                    Button { search.wrappedValue = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(mc("ClearSearch"))
                }
            }
            .padding(.leading, 12)
            .frame(minHeight: 48)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 13))
            Menu {
                if content {
                    Picker(mc("Filter"), selection: $viewModel.contentFilter) {
                        ForEach(ModerationContentFilter.allCases) { Text($0.title).tag($0) }
                    }
                } else {
                    Picker(mc("Filter"), selection: $viewModel.chatFilter) {
                        ForEach(ModerationChatFilter.allCases) { Text($0.title).tag($0) }
                    }
                }
            } label: {
                Label(filter, systemImage: "line.3.horizontal.decrease.circle")
                    .font(AdminType.subheadlineBold).foregroundStyle(AdminSurface.primary)
                    .padding(.horizontal, 10).frame(minHeight: 48)
                    .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 13))
            }
            .accessibilityLabel(mc("Filter")).accessibilityValue(filter)
        }
        .foregroundStyle(AdminSurface.secondaryText)
    }

    @ViewBuilder private var queue: some View {
        let files = viewModel.selectedStream == .content
            ? viewModel.filteredContentItems.map(ModerationFile.listing)
            : viewModel.filteredChatReports.map(ModerationFile.chat)
        if viewModel.waiting { loading }
        if viewModel.cached { notice(mc("Cached"), symbol: "wifi.slash") }
        if viewModel.partial { notice(mc("Incomplete"), symbol: "exclamationmark.triangle") }
        ForEach(viewModel.unavailable, id: \.self) { source in
            let denied = viewModel.reads[source] == .denied
            notice(source.label + " · " + mc(denied ? "Restricted" : "Failed"), symbol: denied ? "lock" : "wifi.exclamationmark")
        }
        if files.isEmpty && !viewModel.waiting && !viewModel.cached && !viewModel.partial && viewModel.unavailable.isEmpty {
            let filtered = viewModel.hasFilters
            VStack(spacing: 10) {
                Image(systemName: filtered ? "magnifyingglass" : "tray").font(.largeTitle).accessibilityHidden(true)
                Text(mc(filtered ? "NoMatch" : "Empty")).font(AdminType.title3)
            }
            .foregroundStyle(AdminSurface.secondaryText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 50)
        }
        if files.isEmpty && viewModel.hasFilters {
            Button(mc("Reset")) { viewModel.clearFilters() }
                .font(AdminType.headline).foregroundStyle(AdminSurface.primary).frame(maxWidth: .infinity, minHeight: 44)
        }
        LazyVStack(spacing: 10) {
            ForEach(files, id: \.key) { file in
                Button { viewModel.file = file } label: {
                    ModerationCaseRow(file: file, progress: viewModel.result(for: file))
                }
                .buttonStyle(ModerationTactileButtonStyle())
            }
        }
    }

    private var loading: some View {
        HStack { ProgressView(); Text(mc("Loading")).font(AdminType.callout) }
            .frame(maxWidth: .infinity, minHeight: 64)
    }

    private func message(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func notice(_ text: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            message(text, symbol: symbol)
            Button(mc("Refresh")) { viewModel.refresh() }
                .font(AdminType.headline).foregroundStyle(AdminSurface.primary).frame(minHeight: 44)
        }
        .caseSurface()
    }
}

private extension View {
    func caseSurface() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct ModerationCaseRow: View {
    let file: ModerationFile
    let progress: CaseProgress?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            switch file {
            case .listing(let item):
                AdminRemoteImage(urlString: item.images.first, targetSize: CGSize(width: 124, height: 124)) {
                    Image(systemName: item.sourceKind.icon).foregroundStyle(AdminSurface.primary)
                }
                .frame(width: 52, height: 60).background(AdminSurface.primarySoft)
                .clipShape(RoundedRectangle(cornerRadius: 12)).accessibilityHidden(true)
                summary(status: item.localizedStatus, title: item.title.isEmpty ? item.sourceKind.label : item.title,
                        subtitle: item.reports.first?.reason ?? item.reportReason ?? item.descriptionText,
                        time: item.activity, reference: String(item.id.prefix(8)), count: item.reportCount,
                        escalated: item.reports.contains { $0.escalated })
            case .chat(let report):
                let parts = report.reason.split(separator: "\n", maxSplits: 1)
                summary(status: report.localizedStatus, title: parts.first.map(String.init) ?? mc("NoReason"),
                        subtitle: parts.count == 2 ? String(parts[1]) : "", time: report.createdAt,
                        reference: String(report.id.suffix(6)))
            }
            if !typeSize.isAccessibilitySize {
                Image(systemName: "chevron.forward").font(.footnote.bold())
                    .foregroundStyle(AdminSurface.secondaryText).accessibilityHidden(true)
            }
        }
        .caseSurface()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func summary(status: String, title: String, subtitle: String, time: Date, reference: String,
                         count: Int = 0, escalated: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Group {
                switch progress {
                case .saving: Label(mc("Saving"), systemImage: "clock")
                case .check: Label(mc("Check"), systemImage: "arrow.clockwise")
                case .confirmed(let outcome): Label(outcome, systemImage: "checkmark.circle")
                case nil:
                    if escalated { Label(mc("Escalated"), systemImage: "exclamationmark.triangle") }
                    else { Text(status) }
                }
            }
            .font(AdminType.footnoteBold).foregroundStyle(AdminSurface.primary)
            Text(title).font(AdminType.title3).foregroundStyle(AdminSurface.primaryText).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            if !subtitle.isEmpty {
                Text(subtitle).font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            }
            Text([relativeTimeString(from: time), count > 0 ? mc("Reports") + " " + count.formatted() : "", "#" + reference]
                .filter { !$0.isEmpty }.joined(separator: "  ·  "))
                .font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}


// MARK: - Conversation evidence

private struct AdminChatReportDossierSheet: View {
    let report: AdminChatReportItem
    @ObservedObject var viewModel: AdminModerationViewModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var expanded = false
    @State private var copied = ""

    private var inline: Bool { typeSize >= .xxLarge || verticalSize == .compact }
    private var current: AdminChatReportItem {
        viewModel.chatReports.first(where: { $0.id == report.id }) ?? report
    }

    var body: some View {
        VStack(spacing: 0) {
            AdminSovereignNavigationBar(title: mc("ChatCase"), statusDotColor: nil, customTopSpacing: 0, onBack: { viewModel.file = nil }) {
                AdminSquircleActionButton(systemImage: "book.closed", accessibilityLabel: mc("Guidelines")) {
                    viewModel.showStandardsSheet = true
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    statement
                    DisclosureGroup(isExpanded: $expanded) {
                        identifier(mc("ReportID"), report.id)
                        identifier(mc("Conversation"), report.chatID)
                        identifier(mc("Reporter"), report.reporterUID)
                        identifier(mc("ReportedUser"), report.reportedUserUID)
                    } label: {
                        Text(mc("Identifiers")).font(AdminType.headline).frame(minHeight: 44)
                    }
                    .tint(AdminSurface.primary)
                    .caseSurface()
                    if current.isPending {
                        DecisionImpact(text: mc("ChatImpact"))
                    }
                    if inline { actions }
                }
                .padding(16).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(AdminSurface.primaryText)
        .background(AdminSurface.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !inline { actions }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
    }

    private var actions: some View {
        CaseActions(file: .chat(report), model: viewModel, reviewedListing: nil)
    }

    private var statement: some View {
        let pieces = report.reason.split(separator: "\n", maxSplits: 1)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return VStack(alignment: .leading, spacing: 12) {
            layout {
                Label(current.localizedStatus, systemImage: current.isPending ? "clock" : "checkmark.circle")
                    .font(AdminType.footnoteBold).foregroundStyle(AdminSurface.primary)
                    .padding(.horizontal, 10).padding(.vertical, 6).background(AdminSurface.primarySoft, in: Capsule())
                if !typeSize.isAccessibilitySize { Spacer() }
                Text(caseDate(report.createdAt)).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
            }
            Text(mc("Statement")).font(AdminType.subheadlineBold).foregroundStyle(AdminSurface.primary)
            Text(pieces.first.map(String.init) ?? mc("NoReason"))
                .font(AdminType.title2).textSelection(.enabled).accessibilityAddTraits(.isHeader)
            if pieces.count > 1 {
                Text(String(pieces[1])).font(AdminType.body).textSelection(.enabled)
            }
            Divider()
            Text(mc("Evidence")).font(AdminType.subheadlineBold).foregroundStyle(AdminSurface.secondaryText)
            Text(mc("NoMessage")).font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
            Text(String(format: mc("Reference"), String(report.id.suffix(6))))
                .font(.footnote.monospaced()).foregroundStyle(AdminSurface.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        .caseSurface()
    }

    @ViewBuilder private func identifier(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Divider()
            Text(label).font(AdminType.footnoteBold).foregroundStyle(AdminSurface.secondaryText)
            HStack {
                Text(value.isEmpty ? mc("Unknown") : value)
                    .font(AdminType.footnote.monospacedDigit()).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !value.isEmpty {
                    Button {
                        UIPasteboard.general.string = value
                        copied = label
                        UIAccessibility.post(notification: .announcement, argument: mc("Copied"))
                    } label: {
                        Image(systemName: copied == label ? "checkmark" : "doc.on.doc")
                            .foregroundStyle(AdminSurface.primary).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(mc("Copy") + " " + label)
                }
            }
        }
        .padding(.top, 6)
    }
}

private struct DecisionImpact: View {
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(mc("Impact")).font(AdminType.headline).accessibilityAddTraits(.isHeader)
            Text(text).font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 6).padding(.horizontal, 4)
    }
}

// MARK: - One decision at a time, scoped to the reviewed evidence

private struct CaseActions: View {
    let file: ModerationFile
    @ObservedObject var model: AdminModerationViewModel
    let reviewedListing: AdminContentItem?
    @State private var confirm: CaseDecision?
    @State private var writing: CaseDecision?

    var body: some View {
        VStack(spacing: 8) {
            switch model.result(for: file) {
            case .saving:
                HStack { ProgressView(); Text(mc("Saving")).font(AdminType.headline) }.frame(minHeight: 48)
            case .check(let message):
                Label(message, systemImage: "exclamationmark.triangle").font(AdminType.callout)
                control(mc("Check"), primary: true) { model.checkStatus(file) }
            case .confirmed(let outcome):
                Label(outcome, systemImage: "checkmark.circle.fill").font(AdminType.headline)
                control(mc("Done"), primary: true) { model.file = nil }
            case nil:
                if case .chat(let report) = file, !report.isPending {
                    control(mc("Done"), primary: false) { model.file = nil }
                } else if !model.canManage {
                    Label(mc("ReadOnly"), systemImage: "eye").font(AdminType.callout)
                } else if model.role == .waiting || model.waiting {
                    ProgressView(mc("Loading")).frame(minHeight: 48)
                } else if !model.mayDecide(file) {
                    Text(model.unavailableReason(file)).font(AdminType.callout)
                    control(mc("BackToInbox"), primary: false) { model.file = nil }
                } else {
                    switch file {
                    case .chat:
                        choice(.resolve, primary: true)
                        choice(.dismissChat)
                    case .listing(let item):
                        if item.reports.isEmpty {
                            choice(.approve, primary: true)
                            choice(.reject)
                        } else {
                            choice(.dismissReports, primary: true)
                            if reviewedListing != nil { choice(.remove) }
                        }
                    }
                }
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(AdminSurface.primaryText)
        .frame(maxWidth: 728)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(AdminSurface.surface.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Divider() }
        .confirmationDialog(mc("Confirm"), isPresented: Binding(
            get: { confirm != nil }, set: { if !$0 { confirm = nil } }
        ), titleVisibility: .visible, presenting: confirm) { decision in
            Button(decision.title(file)) { model.submit(file, decision) }
            Button(mc("Cancel"), role: .cancel) {}
        } message: { decision in
            switch decision {
            case .dismissReports: Text(mc("DismissImpact"))
            case .approve: Text(mc("ApproveImpact"))
            default: Text(mc("ChatImpact"))
            }
        }
        .sheet(item: $writing) { decision in
            AdminRejectionReasonSheet(file: file, decision: decision, model: model, reviewedListing: reviewedListing)
        }
    }

    private func choice(_ decision: CaseDecision, primary: Bool = false) -> some View {
        control(decision.title(file), primary: primary) {
            if decision.needsReason { writing = decision } else { confirm = decision }
        }
    }

    private func control(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(AdminType.headline)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(primary ? Color.white : AdminSurface.primary)
                .padding(.vertical, 8).padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(primary ? AdminSurface.primary : AdminSurface.primarySoft, in: RoundedRectangle(cornerRadius: 15))
        }
        .buttonStyle(ModerationTactileButtonStyle())
    }
}

private struct AdminRejectionReasonSheet: View {
    let file: ModerationFile
    let decision: CaseDecision
    @ObservedObject var model: AdminModerationViewModel
    let reviewedListing: AdminContentItem?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool
    @State private var confirming = false
    private let reasons = ["Safety", "MisleadingImage", "Contact", "MisleadingPrice", "Repeated", "Species"]

    private var note: String {
        let reason = model.presets[file].map { mc($0) } ?? ""
        let details = (model.drafts[file] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return [reason, details].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(mc("ReasonPrompt")).font(AdminType.body)
                    VStack(spacing: 0) {
                        ForEach(reasons, id: \.self) { key in
                            let selected = model.presets[file] == key
                            Button {
                                model.presets[file] = selected ? nil : key
                            } label: {
                                HStack(spacing: 12) {
                                    Text(mc(key)).font(AdminType.body)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .accessibilityHidden(true)
                                }
                                .padding(.vertical, 8).frame(minHeight: 48)
                                .foregroundStyle(selected ? AdminSurface.primary : AdminSurface.primaryText)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                            if key != reasons.last { Divider() }
                        }
                    }
                    .caseSurface()
                    TextField(mc("Note"), text: Binding(
                        get: { model.drafts[file] ?? "" },
                        set: { model.drafts[file] = $0 }
                    ), axis: .vertical)
                        .focused($editing).font(AdminType.body).lineLimit(3...10).caseSurface()
                    Text(caseCounter(note.utf16.count, 600))
                        .font(AdminType.footnote).monospacedDigit()
                        .foregroundStyle(note.utf16.count > 600 ? AdminSurface.danger : AdminSurface.secondaryText)
                    if note.utf16.count > 600 { Text(mc("Shorten")).font(AdminType.callout) }
                    if !model.mayDecide(file) { Text(mc("Changed")).font(AdminType.callout) }
                    Button(role: .destructive) { editing = false; confirming = true } label: {
                        Text(decision.title(file)).font(AdminType.headline)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent).tint(AdminSurface.danger)
                    .disabled(note.isEmpty || note.utf16.count > 600 || !model.mayDecide(file))
                    .confirmationDialog(decision.title(file), isPresented: $confirming, titleVisibility: .visible) {
                        Button(decision.title(file), role: .destructive) {
                            model.submit(file, decision, note: note, reviewedListing: reviewedListing)
                            dismiss()
                        }
                        Button(mc("Cancel"), role: .cancel) {}
                    } message: {
                        Text(mc(decision == .remove ? "RemoveImpact" : "RejectImpact"))
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AdminSurface.background.ignoresSafeArea())
            .navigationTitle(decision.title(file))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(mc("Cancel")) { dismiss() } }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(mc("Done")) { editing = false }
                }
            }
        }
    }
}


// MARK: - Listing review

private struct AdminModerationDossierSheet: View {
    let original: AdminContentItem
    @ObservedObject var viewModel: AdminModerationViewModel
    let onBack: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var selectedImageIndex = 0
    @State private var copiedFieldID: String?
    @State private var live: AdminContentItem?
    @State private var readFinished = false
    @State private var expanded = false

    private var inline: Bool { typeSize >= .xxLarge || verticalSize == .compact }
    private var item: AdminContentItem { live ?? original }
    private var isReport: Bool { !original.reports.isEmpty }
    private var loadListing: Bool {
        isReport && (original.sourceKind == .petAd || original.sourceKind == .service)
    }
    private var actions: some View {
        CaseActions(file: .listing(original), model: viewModel, reviewedListing: live)
    }

    private func copyValue(_ value: String, fieldID: String, toast: String) {
        UIPasteboard.general.string = value
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        copiedFieldID = fieldID
        UIAccessibility.post(notification: .announcement, argument: toast)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            if copiedFieldID == fieldID { copiedFieldID = nil }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            AdminSovereignNavigationBar(title: mc(isReport ? "ListingCase" : "Publication"), statusDotColor: nil, customTopSpacing: 0, onBack: onBack) {
                AdminSquircleActionButton(systemImage: "book.closed", accessibilityLabel: mc("Guidelines")) {
                    viewModel.showStandardsSheet = true
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if isReport || item.isFlagged || !(item.reportReason ?? "").isEmpty { reportAlertCard }
                    if isReport && live == nil {
                        if loadListing && !readFinished { ProgressView(mc("LoadListing")) }
                        else {
                            Label(mc("Snapshot"), systemImage: "doc.text").font(AdminType.callout)
                                .foregroundStyle(AdminSurface.secondaryText)
                        }
                    }
                    identityAndValuationCard
                    heroMediaStage
                    if !item.descriptionText.isEmpty { descriptionCard }
                    DisclosureGroup(isExpanded: $expanded) {
                        forensicMetadataCard
                    } label: {
                        Text(mc("Identifiers")).font(AdminType.headline).frame(minHeight: 44)
                    }
                    .tint(AdminSurface.primary)
                    .caseSurface()
                    if viewModel.canManage {
                        DecisionImpact(text: mc(isReport ? (live == nil ? "DismissImpact" : "ReportImpact") : "PublicationImpact"))
                    }
                    if inline { actions }
                }
                .padding(16).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(AdminSurface.primaryText)
        .background(AdminSurface.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !inline { actions }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .task(id: viewModel.reviewRevision) {
            // Reports contain only a small snapshot. Request the current record
            // once, under the caller's normal read permissions, on opening a case.
            guard loadListing, viewModel.role == .ready, let uid = Auth.auth().currentUser?.uid else { return }
            readFinished = false
            live = nil
            defer { if !Task.isCancelled { readFinished = true } }
            guard let document = try? await Firestore.firestore().collection(original.collectionName)
                .document(original.id).getDocument(source: .server),
                  !Task.isCancelled, uid == Auth.auth().currentUser?.uid,
                  var listing = AdminContentItem.listing(document),
                  !original.ownerID.isEmpty, original.ownerID == listing.ownerID else { return }
            listing.reports = original.reports
            selectedImageIndex = 0
            live = listing
        }
    }

    private var reportAlertCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isReport ? mc("CaseReports") + " · " + item.reportCount.formatted() : mc("Flagged"))
                .font(AdminType.headline).foregroundStyle(AdminSurface.primary)
                .accessibilityAddTraits(.isHeader)
            if !isReport {
                Text(item.reportReason.flatMap { $0.isEmpty ? nil : $0 } ?? mc("NoReason")).font(AdminType.body)
            }
            ForEach(item.reports) { report in
                Divider()
                if report.escalated {
                    Label(mc("Escalated"), systemImage: "exclamationmark.triangle")
                        .font(AdminType.footnoteBold).foregroundStyle(AdminSurface.danger)
                }
                Text(report.reason).font(AdminType.body).textSelection(.enabled)
                if !report.title.isEmpty && report.title != item.title {
                    Text(mc("ReportedTitle") + " · " + report.title)
                        .font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText)
                }
                Text(caseDate(report.submitted)).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .caseSurface()
    }

    private var identityAndValuationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(item.sourceKind.label + "  ·  " + relativeTimeString(from: item.createdAt), systemImage: item.sourceKind.icon)
                .font(AdminType.subheadlineBold).foregroundStyle(AdminSurface.secondaryText)
            Text(item.title.isEmpty ? mc("Untitled") : item.title)
                .font(AdminType.title2).textSelection(.enabled).accessibilityAddTraits(.isHeader)
            if let price = item.price, price > 0 {
                let amount = String(format: "%.2f %@", price, Language.get("SAR", alter: nil))
                Text(mc("Price") + "  ·  " + amount)
                    .font(AdminType.headline).monospacedDigit().foregroundStyle(AdminSurface.primary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .caseSurface()
    }


    // MARK: - Listing photos

    @ViewBuilder
    private var heroMediaStage: some View {
        if !item.images.isEmpty {
            VStack(spacing: AdminSpacing.md) {
                ZStack {
                    if item.images.count == 1, let first = item.images.first, let url = URL(string: first) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            viewModel.selectedLightboxURL = first
                        } label: {
                            AdminRemoteImage(url: url, contentMode: .fill, targetSize: CGSize(width: 800, height: 540)) {
                                mediaPlaceholder
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 268)
                            .clipped()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(mc("Enlarge"))
                    } else {
                        TabView(selection: $selectedImageIndex) {
                            ForEach(Array(item.images.enumerated()), id: \.element) { idx, urlString in
                                if let url = URL(string: urlString) {
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        viewModel.selectedLightboxURL = urlString
                                    } label: {
                                        AdminRemoteImage(url: url, contentMode: .fill, targetSize: CGSize(width: 800, height: 540)) {
                                            mediaPlaceholder
                                        }
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 268)
                                        .clipped()
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(mc("Enlarge") + " " + (idx + 1).formatted())
                                    .tag(idx)
                                }
                            }
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                        .frame(height: 268)
                    }

                    VStack {
                        Spacer()
                        HStack {
                            if item.images.count > 1 {
                                Text(caseCounter(selectedImageIndex + 1, item.images.count))
                                    .font(.footnote.monospacedDigit())
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Color.black.opacity(0.65), in: Capsule())
                            }
                            Spacer()
                            Button {
                                let index = min(max(selectedImageIndex, 0), item.images.count - 1)
                                viewModel.selectedLightboxURL = item.images[index]
                            } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .frame(width: 44, height: 44)
                                    .background(Color.black.opacity(0.65), in: Circle())
                            }
                            .accessibilityLabel(mc("Enlarge"))
                        }
                        .foregroundStyle(.white)
                    }
                    .padding(12)
                }
                .clipShape(RoundedRectangle(cornerRadius: AdminRadius.hero, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: AdminRadius.hero, style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.12) : AdminSurface.hairline.opacity(0.85),
                            lineWidth: 1
                        )
                        .allowsHitTesting(false)
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.08),
                    radius: 16,
                    x: 0,
                    y: 6
                )

                // Interactive Thumbnail Strip when multiple photos exist
                if item.images.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: AdminSpacing.sm) {
                            ForEach(Array(item.images.enumerated()), id: \.element) { idx, urlString in
                                if let url = URL(string: urlString) {
                                    let isSelected = idx == selectedImageIndex
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        withAnimation(reduceMotion ? nil : AdminAnimation.standard) {
                                            selectedImageIndex = idx
                                        }
                                    } label: {
                                        AdminRemoteImage(url: url, contentMode: .fill, targetSize: CGSize(width: 120, height: 120)) {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(AdminSurface.control)
                                        }
                                        .frame(width: 60, height: 60)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(
                                                    isSelected ? AdminSurface.primary : AdminSurface.hairline.opacity(0.7),
                                                    lineWidth: isSelected ? 2 : 0.8
                                                )
                                        )
                                        .opacity(isSelected ? 1.0 : 0.72)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(mc("Image") + " " + (idx + 1).formatted())
                                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        } else {
            Label(mc("NoMedia"), systemImage: "photo.slash")
                .font(AdminType.callout).foregroundStyle(AdminSurface.secondaryText).caseSurface()
        }
    }

    private var mediaPlaceholder: some View {
        ZStack {
            AdminSurface.control
            Image(systemName: "photo")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(AdminSurface.secondaryText.opacity(0.5))
        }
    }

    // MARK: - Listing description

    private var descriptionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(AdminSurface.control)
                        .frame(width: 30, height: 30)
                    Image(systemName: "text.alignright")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(AdminSurface.secondaryText)
                }

                Text(mc("Description"))
                    .font(AdminType.headline)
                    .foregroundStyle(AdminSurface.primaryText)

                Spacer()

                Button {
                    copyValue(
                        item.descriptionText,
                        fieldID: "description",
                        toast: mc("Copied")
                    )
                } label: {
                    Image(systemName: copiedFieldID == "description" ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(copiedFieldID == "description" ? AdminSurface.emerald : AdminSurface.secondaryText)
                        .frame(width: 44, height: 44)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mc("Copy"))
            }

            Text(item.descriptionText)
                .font(AdminType.callout)
                .foregroundStyle(AdminSurface.primaryText)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AdminSurface.control.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(AdminSpacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AdminRadius.large, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: AdminRadius.large, style: .continuous)
                        .strokeBorder(AdminSurface.hairline.opacity(0.8), lineWidth: 0.9)
                )
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.035), radius: 10, x: 0, y: 3)
    }

    // MARK: - Case identifiers

    private var forensicMetadataCard: some View {
        VStack(spacing: 0) {
            forensicRow(
                id: "docId",
                icon: "doc.text.magnifyingglass",
                label: mc("DocumentID"),
                value: item.id,
                isTechnicalIdentifier: true,
                copyable: true
            )

            forensicDivider

            forensicRow(
                id: "collection",
                icon: "tray.full.fill",
                label: mc("Collection"),
                value: item.collectionName,
                isTechnicalIdentifier: true,
                copyable: false
            )

            forensicDivider

            forensicRow(
                id: "ownerId",
                icon: "person.text.rectangle.fill",
                label: mc("OwnerID"),
                value: item.ownerID.isEmpty ? mc("Unknown") : item.ownerID,
                isTechnicalIdentifier: !item.ownerID.isEmpty,
                copyable: !item.ownerID.isEmpty
            )

            if item.createdAt != .distantPast {
                forensicDivider
                forensicRow(
                    id: "createdAt",
                    icon: "calendar.badge.clock",
                    label: mc("CreatedAt"),
                    value: caseDate(item.createdAt),
                    isTechnicalIdentifier: false,
                    copyable: false
                )
            }
        }
    }

    private var forensicDivider: some View {
        Divider()
            .background(AdminSurface.hairline.opacity(0.55))
            .padding(.leading, 52)
    }

    private func forensicRow(
        id: String,
        icon: String,
        label: String,
        value: String,
        isTechnicalIdentifier: Bool,
        copyable: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(label, systemImage: icon).font(AdminType.footnoteBold).foregroundStyle(AdminSurface.secondaryText)
            HStack {
                Text(verbatim: value)
                    .font(isTechnicalIdentifier ? AdminType.footnote.monospacedDigit() : AdminType.callout)
                    .environment(\.layoutDirection, isTechnicalIdentifier ? .leftToRight : (Language.isRTL() ? .rightToLeft : .leftToRight))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if copyable {
                    Button { copyValue(value, fieldID: id, toast: mc("Copied")) } label: {
                        Image(systemName: copiedFieldID == id ? "checkmark.circle.fill" : "doc.on.doc")
                            .foregroundStyle(AdminSurface.primary).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(mc("Copy") + " " + label)
                }
            }
        }
        .padding(.vertical, 12)
    }
}

// MARK: - Community Safety Standards Sheet

private struct ModerationStandardsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    standardSection(
                        icon: "shield.lefthalf.filled",
                        title: mc("Rule0"),
                        color: Color(uiColor: .ppPrimary),
                        points: [
                            mc("Rule1"),
                            mc("Rule2"),
                            mc("Rule3")
                        ]
                    )

                    standardSection(
                        icon: "pawprint.fill",
                        title: mc("Rule4"),
                        color: Color(uiColor: .ppSuccess),
                        points: [
                            mc("Rule5"),
                            mc("Rule6"),
                            mc("Rule7")
                        ]
                    )

                    standardSection(
                        icon: "photo.on.rectangle.angled",
                        title: mc("Rule8"),
                        color: .orange,
                        points: [
                            mc("Rule9"),
                            mc("Rule10"),
                            mc("Rule11")
                        ]
                    )
                }
                .padding(16)
            }
            .background(AdminSurface.background.ignoresSafeArea())
            .navigationTitle(mc("Guidelines"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(mc("Done")) {
                        dismiss()
                    }
                }
            }
        }
    }

    private func standardSection(icon: String, title: String, color: Color, points: [String]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(color)
                Text(title)
                    .font(AdminType.headline)
                    .foregroundStyle(AdminSurface.primaryText)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(points, id: \.self) { pt in
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(color)
                            .frame(width: 6, height: 6)
                            .padding(.top, 6)
                        Text(pt)
                            .font(AdminType.callout)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AdminSurface.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(color.opacity(0.2), lineWidth: 1)
                )
        )
    }
}

// MARK: - Full-Screen Image Lightbox

private struct LightboxMediaItem: Identifiable {
    var id: String { url }
    let url: String
}

private struct ModerationLightboxView: View {
    let imageURL: String
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let url = URL(string: imageURL) {
                AdminRemoteImage(url: url, contentMode: .fit, targetSize: CGSize(width: 1200, height: 1200)) {
                    ProgressView().tint(.white)
                }
                .edgesIgnoringSafeArea(.all)
            }

            // Floating Dismiss Button
            VStack {
                HStack {
                    Spacer()
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onDismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(16)
                    }
                    .accessibilityLabel(mc("Done"))
                }
                Spacer()
            }
        }
    }
}

// MARK: - Tactile Button Style

private struct ModerationTactileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - Helper Functions

private func relativeTimeString(from date: Date) -> String {
    guard date != .distantPast else { return mc("NoDate") }
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .short
    formatter.locale = Locale(identifier: Language.currentLanguageCode())
    return formatter.localizedString(for: date, relativeTo: Date())
}
