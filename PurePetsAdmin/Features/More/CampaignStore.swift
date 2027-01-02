// Campaign Studio • permission snapshots, revision-checked writes and media intake
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
@preconcurrency import FirebaseAuth
@preconcurrency import FirebaseAppCheck
@preconcurrency import FirebaseFirestore
@preconcurrency import FirebaseFunctions
@preconcurrency import FirebaseStorage

struct CampaignAccess: Equatable, Sendable {
    var uid = ""
    var view = false
    var edit = false
    var publish = false
    var settings = false
    var groups = false

    func mayPublish(_ card: BannerCampaign) -> Bool {
        publish && !card.editor.isEmpty && card.editor != uid &&
        [.draft, .paused].contains(card.status) && card.phase(at: Date()) != .expired
    }
}

enum CampaignCommand {
    case save(BannerCampaign, Data?)
    case publish(BannerCampaign)
    case pause(BannerCampaign)
    case archive(BannerCampaign)
    case reorder([BannerCampaign])
    case settings(BannerSettings)

    var title: String {
        switch self {
        case .save: bc("save")
        case .publish: bc("publish")
        case .pause: bc("pause")
        case .archive: bc("archive")
        case .reorder: bc("order")
        case .settings: bc("saveSettings")
        }
    }
}

// Synthetic inputs only. A sample cannot address a customer or be used for publication.
struct CampaignAudienceSample: Equatable {
    var appVersion = ""
    var city = ""
    var pet = ""
    var segment = ""
    var newUser = false

    var valid: Bool {
        appVersion.bcTrim.bcMatches(#"^[0-9]+(?:\.[0-9]+){0,3}(?:-[0-9A-Za-z.-]+)?$"#) &&
            appVersion.bcTrim.utf16.count <= 40 && city.bcText(120) && pet.bcText(80) && segment.bcText(80)
    }

    func payload(arabic: Bool) -> BannerDocument {
        ["locale": arabic ? "ar" : "en", "platform": "ios", "appVersion": appVersion.bcTrim,
         "city": city.bcTrim, "petType": pet.bcTrim, "segment": segment.bcTrim, "isNewUser": newUser]
    }

    static let reasons: Set<String> = ["home", "surface", "language", "scheduled", "expired", "platform",
        "version", "pet", "city", "segment", "newUser", "media", "route", "unpublished", "notSelected"]

    static func explanation(_ response: BannerDocument) throws -> String {
        let sample = response.bcMap("placement")
        let reason = sample.bcString("reason")
        if reason == "shown" {
            let position = sample.bcInt("position")
            let count = sample.bcInt("count")
            guard position > 0, count >= position else { throw CampaignProblem.rejected }
            return String(format: bc("sampleShown"), position, count)
        }
        guard reasons.contains(reason) else { throw CampaignProblem.rejected }
        return bc("sample_" + reason)
    }
}

struct CampaignDelivery {
    let campaignID: String
    let revision: Int
    let settingsRevision: Int
    let mediaReady: Bool
    let destinationReady: Bool
    let usedFallback: Bool
    let fallbackReady: Bool?
    let surfaceEnabled: Bool
    let locales: [String]
    let reason: String
    let homePlacement: String

    init(_ result: BannerDocument, for card: BannerCampaign) throws {
        guard result.bcString("campaignId") == card.id, result.bcInt("revision", -1) == card.revision,
              let settings = result["settingsRevision"] as? Int, settings >= 0,
              let media = result["mediaReady"] as? Bool, let route = result["destinationReady"] as? Bool,
              let fallback = result["usedFallback"] as? Bool, let enabled = result["surfaceEnabled"] as? Bool,
              !fallback || (card.fallback != nil && result["fallbackReady"] as? Bool == true && route),
              let supported = result["locales"] as? [String] else { throw CampaignProblem.rejected }
        campaignID = card.id
        revision = card.revision
        settingsRevision = settings
        mediaReady = media
        destinationReady = route
        usedFallback = fallback
        fallbackReady = result["fallbackReady"] as? Bool
        surfaceEnabled = enabled
        locales = supported
        reason = result.bcString("reason")
        homePlacement = result.bcString("homePlacement")
    }

    var canDeliver: Bool { mediaReady && destinationReady && surfaceEnabled && !locales.isEmpty }
    var primaryResult: String {
        Self.destinationMessage(eligible: destinationReady && !usedFallback, reason: reason)
    }

    static func destinationMessage(eligible: Bool, reason: String) -> String {
        if eligible { return bc("passes") }
        switch reason {
        case "external_domain_not_approved": return bc("domainBlocked")
        case "whatsapp_template_not_approved": return bc("templateUnavailable")
        case "collection_empty": return bc("noOffers")
        case "target_not_found", "target_not_publicly_eligible", "target_not_authorized_for_user": return bc("targetMissing")
        case "screen_not_approved": return bc("chooseScreen")
        default: return bc("fails")
        }
    }
    var message: String {
        if !mediaReady { return bc("imageMissing") }
        if !destinationReady { return primaryResult }
        if !surfaceEnabled { return bc("disabled") }
        if locales.isEmpty { return bc("noLanguageMatch") }
        return bc(usedFallback ? "usingBackup" : "routeReady")
    }
}

enum CampaignProblem: Error, Equatable {
    case access, invalid, photo, rejected, session, uploadDenied, registrationDenied, draftDenied
    case verificationFailed, uploadFailed, registrationFailed, draftUnconfirmed

    static func isSessionFailure(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == "PPStaffSessionVerificationError" ||
            (["FIRFirestoreErrorDomain", "com.firebase.firestore"].contains(e.domain) && e.code == FirestoreErrorCode.unauthenticated.rawValue) ||
            (e.domain == FunctionsErrorDomain && e.code == FunctionsErrorCode.unauthenticated.rawValue) ||
            (e.domain == StorageErrorDomain && e.code == StorageErrorCode.unauthenticated.rawValue)
    }

    static func isDenied(_ error: Error) -> Bool {
        let e = error as NSError
        return (["FIRFirestoreErrorDomain", "com.firebase.firestore"].contains(e.domain) && e.code == FirestoreErrorCode.permissionDenied.rawValue) ||
            (e.domain == FunctionsErrorDomain && e.code == FunctionsErrorCode.permissionDenied.rawValue) ||
            (e.domain == StorageErrorDomain && e.code == StorageErrorCode.unauthorized.rawValue)
    }

    static func isConflict(_ error: Error) -> Bool {
        let failure = error as NSError
        return failure.domain == FunctionsErrorDomain &&
            (failure.code == FunctionsErrorCode.aborted.rawValue || failure.code == FunctionsErrorCode.alreadyExists.rawValue)
    }
    static func message(_ error: Error) -> String {
        if let issue = error as? CampaignProblem {
            switch issue {
            case .access: return bc("noAccess")
            case .session: return bc("sessionFailed")
            case .uploadDenied: return bc("uploadDenied")
            case .registrationDenied: return bc("registrationDenied")
            case .verificationFailed: return bc("verificationFailed")
            case .draftDenied: return bc("draftDenied")
            case .uploadFailed: return bc("uploadFailed")
            case .registrationFailed: return bc("registrationFailed")
            case .draftUnconfirmed: return bc("draftUnconfirmed")
            case .invalid: return bc("invalid")
            case .photo: return bc("badImage")
            case .rejected: return bc("unavailable")
            }
        }
        let failure = error as NSError
        guard failure.domain == FunctionsErrorDomain else { return bc("unavailable") }
        switch FunctionsErrorCode(rawValue: failure.code) {
        case .unauthenticated: return bc("sessionFailed")
        case .permissionDenied: return bc("noAccess")
        case .aborted, .alreadyExists: return bc("conflict")
        case .failedPrecondition: return bc("blocked")
        case .invalidArgument: return bc("invalid")
        default: return bc("unavailable")
        }
    }
}

struct CampaignWork {
    let owner: String
    let initial: BannerCampaign
    let draft: BannerCampaign
    let photo: Data?
    let arabic: Bool
}

@MainActor
final class CampaignStore: ObservableObject {
    @Published private(set) var access = CampaignAccess()
    @Published private(set) var cards: [BannerCampaign] = []
    @Published private(set) var settings: BannerSettings?
    @Published private(set) var loading = true
    @Published private(set) var saving = false
    @Published private(set) var failure: String?
    @Published private(set) var partial = false
    @Published private(set) var refreshID = UUID()
    @Published var notice: String?
    // Only keep private work in this library session. Never persist unfinished
    // targeting or artwork to shared defaults or a server-readable campaign.
    @Published var unfinished: CampaignWork?
    private var generation = UUID()
    private var accountListener: AuthStateDidChangeListenerHandle?
    // Keep only the last interrupted upload, scoped to its author and draft.
    private var pendingUpload: (owner: String, card: String, bytes: Data, asset: String, registered: Bool)?
    var nextPosition: Int {
        let last = cards.lazy.filter { $0.status != .archived }.map(\.position).max() ?? 0
        return min(9_999, last) + 1
    }

    func start() {
        guard accountListener == nil else { return }
        accountListener = Auth.auth().addStateDidChangeListener { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.accountListener != nil else { return }
                if self.access.uid != Auth.auth().currentUser?.uid { self.reset() }
                await self.refresh()
            }
        }
    }

    func stop() {
        unfinished = nil
        pendingUpload = nil
        if let accountListener { Auth.auth().removeStateDidChangeListener(accountListener) }
        accountListener = nil
        generation = UUID()
    }

    private func reset() {
        unfinished = nil
        pendingUpload = nil
        access = CampaignAccess()
        cards = []
        settings = nil
        partial = false
        notice = nil
        failure = nil
    }

    private static func permissions(_ uid: String) async throws -> CampaignAccess {
        try await withCheckedThrowingContinuation { continuation in
            PPStaffAuth.shared().refreshCurrentStaff { staff, error in
                if let error { continuation.resume(throwing: error); return }
                guard let staff, staff.uid == uid, staff.isActive() else {
                    continuation.resume(throwing: CampaignProblem.access)
                    return
                }
                func global(_ key: String) -> Bool {
                    staff.hasGlobalCampaignPermission(key)
                }
                let view = global(kStaffPermCampaignsView)
                continuation.resume(returning: CampaignAccess(uid: uid, view: view,
                    edit: view && global(kStaffPermCampaignsEdit),
                    publish: view && global(kStaffPermCampaignsPublish),
                    settings: view && global(kStaffPermCampaignsSettings),
                    groups: staff.canManageBannerGroups))
            }
        }
    }

    func refresh() async {
        await refresh(retrySession: true)
    }

    private func refresh(retrySession: Bool) async {
        let attempt = UUID()
        generation = attempt
        loading = true
        failure = nil
        defer { if generation == attempt { loading = false } }
        guard let uid = Auth.auth().currentUser?.uid else { reset(); failure = bc("noAccess"); return }
        if access.uid != uid { reset() }
        do {
            let rights = try await Self.permissions(uid)
            guard generation == attempt, Auth.auth().currentUser?.uid == uid else { return }
            access = rights
            if !rights.edit { pendingUpload = nil; unfinished = nil }
            if !rights.view {
                cards = []
                settings = nil
                if !rights.groups { failure = bc("noAccess") }
                return
            }
            async let info = requestData("getCampaignActionSettings", [:], uid: uid)
            var payload: BannerDocument = [:]
            var collected: [BannerCampaign] = []
            var seen = Set<String>()
            var cursors = Set<String>()
            var incomplete = false
            repeat {
                try Task.checkCancellation()
                let page = try await call("listCampaignCards", payload, uid)
                guard generation == attempt, Auth.auth().currentUser?.uid == uid else { return }
                guard let documents = page["cards"] as? [BannerDocument] else { throw CampaignProblem.rejected }
                for document in documents {
                    guard let card = BannerCampaign(document), seen.insert(card.id).inserted else {
                        incomplete = true
                        continue
                    }
                    collected.append(card)
                }
                if page["nextCursor"] == nil {
                    // A server without the pagination contract cannot guarantee complete membership.
                    incomplete = true
                    break
                }
                if page["nextCursor"] is NSNull { break }
                let cursor = page.bcMap("nextCursor")
                let id = cursor.bcString("id")
                guard !id.isEmpty, cursors.insert(id).inserted, !documents.isEmpty else {
                    throw CampaignProblem.rejected
                }
                // Keep an existing detail screen intact until its entire replacement is available.
                if cards.isEmpty { cards = collected; partial = true }
                payload = ["cursor": cursor]
            } while true
            let config = try? await info
            guard generation == attempt, Auth.auth().currentUser?.uid == uid else { return }
            partial = incomplete
            cards = collected
            refreshID = attempt
            settings = nil
            if let config, let data = try? decode(config), data["surface"] != nil, data["settings"] != nil {
                settings = BannerSettings(data)
            }
        } catch {
            guard generation == attempt else { return }
            if retrySession, CampaignProblem.isSessionFailure(error), Auth.auth().currentUser?.uid == uid {
                do {
                    try await renewCredentials(for: uid, refreshAppCheck: true)
                    guard generation == attempt, !Task.isCancelled else { return }
                    await refresh(retrySession: false)
                    return
                } catch {
                    guard generation == attempt else { return }
                    if Auth.auth().currentUser?.uid != uid { reset() }
                    failure = bc("sessionFailed")
                    return
                }
            }
            if (error as? CampaignProblem) == .access || CampaignProblem.isDenied(error) ||
                CampaignProblem.isSessionFailure(error) || Auth.auth().currentUser?.uid != uid {
                reset()
            }
            failure = CampaignProblem.isSessionFailure(error) ? bc("sessionFailed") : CampaignProblem.message(error)
        }
    }

    private func requestData(_ name: String, _ payload: BannerDocument, uid: String) async throws -> Data {
        guard !uid.isEmpty, Auth.auth().currentUser?.uid == uid else { throw CampaignProblem.access }
        // Never transfer a mutable form dictionary across isolation domains.
        guard JSONSerialization.isValidJSONObject(payload) else { throw CampaignProblem.invalid }
        let request = try JSONSerialization.data(withJSONObject: payload)
        let bytes = try await Self.invoke(name, request: request)
        guard Auth.auth().currentUser?.uid == uid, access.uid == uid else { throw CampaignProblem.access }
        return bytes
    }

    // Home Control does not need the campaign library or its private targeting data.
    static func homePreview(sample: CampaignAudienceSample, arabic: Bool, uid: String) async throws -> HomeCampaignPreview {
        guard sample.valid else { throw CampaignProblem.invalid }
        guard !uid.isEmpty, Auth.auth().currentUser?.uid == uid,
              try await permissions(uid).view, Auth.auth().currentUser?.uid == uid else { throw CampaignProblem.access }
        try Task.checkCancellation()
        let request = try JSONSerialization.data(withJSONObject: ["homePreview": sample.payload(arabic: arabic)])
        let bytes = try await invoke("listCampaignCards", request: request)
        try Task.checkCancellation()
        guard Auth.auth().currentUser?.uid == uid else { throw CampaignProblem.access }
        guard let result = try JSONSerialization.jsonObject(with: bytes) as? BannerDocument else {
            throw CampaignProblem.rejected
        }
        return try HomeCampaignPreview(result, arabic: arabic)
    }

    private nonisolated static func invoke(_ name: String, request: Data) async throws -> Data {
        let endpoint = Functions.functions(region: "us-central1").httpsCallable(name)
        let result = try await endpoint.call(try JSONSerialization.jsonObject(with: request))
        guard JSONSerialization.isValidJSONObject(result.data) else { throw CampaignProblem.rejected }
        return try JSONSerialization.data(withJSONObject: result.data)
    }

    private func decode(_ data: Data) throws -> BannerDocument {
        guard let doc = try JSONSerialization.jsonObject(with: data) as? BannerDocument else {
            throw CampaignProblem.rejected
        }
        return doc
    }

    private func call(_ name: String, _ payload: BannerDocument, _ uid: String) async throws -> BannerDocument {
        try decode(await requestData(name, payload, uid: uid))
    }

    func metrics(_ id: String) async throws -> [String: Int] {
        let doc = try await call("listCampaignCards", ["metricsCampaignId": id], access.uid)
        guard doc.bcString("campaignId") == id, let values = doc["metrics"] as? [String: Int] else {
            throw CampaignProblem.rejected
        }
        return values
    }

    func review(_ card: BannerCampaign) async throws -> CampaignDelivery {
        guard access.view else { throw CampaignProblem.access }
        let response = try await call("listCampaignCards",
            ["reviewCampaignId": card.id, "expectedRevision": card.revision], access.uid)
        return try CampaignDelivery(response, for: card)
    }

    func placement(_ card: BannerCampaign, sample: CampaignAudienceSample, arabic: Bool) async throws -> String {
        guard access.view else { throw CampaignProblem.access }
        guard sample.valid else { throw CampaignProblem.invalid }
        let response = try await call("listCampaignCards",
            ["reviewCampaignId": card.id, "expectedRevision": card.revision,
             "previewAudience": sample.payload(arabic: arabic)], access.uid)
        _ = try CampaignDelivery(response, for: card)
        return try CampaignAudienceSample.explanation(response)
    }

    func test(_ action: BannerAction) async throws -> (eligible: Bool, message: String) {
        guard access.edit, action.isValid else { throw CampaignProblem.invalid }
        let doc = try await call("testCampaignAction", ["action": action.payload, "collectionItems": true], access.uid)
        guard let result = doc["eligible"] as? Bool else { throw CampaignProblem.rejected }
        return (result, CampaignDelivery.destinationMessage(eligible: result, reason: doc.bcString("reason")))
    }

    func imports(source: CampaignImportSource?) async throws -> [CampaignImportCandidate] {
        let uid = access.uid
        guard access.groups, access.edit, Auth.auth().currentUser?.uid == uid else { throw CampaignProblem.access }
        let groups = Firestore.firestore().collection("MainBannersViewsCol")
        let records: [(String, BannerDocument)]
        if let source {
            guard source.owner == uid else { throw CampaignProblem.access }
            guard !source.group.isEmpty, !source.group.contains("/") else { throw CampaignProblem.invalid }
            let group = try await groups.document(source.group).getDocument(source: .server)
            records = [(group.documentID, group.data() ?? [:])]
        } else {
            let snapshot = try await groups.getDocuments(source: .server)
            records = snapshot.documents.map { ($0.documentID, $0.data()) }
        }
        try Task.checkCancellation()
        guard access.uid == uid, access.groups, access.edit, Auth.auth().currentUser?.uid == uid else {
            throw CampaignProblem.access
        }
        let position = nextPosition
        let candidates = records.flatMap { group, record in
            let children = record["ChildsPannersModels"] as? [BannerDocument] ?? []
            return children.map { CampaignImportCandidate($0, groupID: group, position: position) }
        }
        guard let source, !source.banner.isEmpty else { return candidates }
        // Never substitute a different banner after a concurrent group edit.
        return candidates.filter { $0.sourceID == source.banner }
    }

    private func renewCredentials(for uid: String, refreshAppCheck: Bool) async throws {
        guard let user = Auth.auth().currentUser, user.uid == uid else { throw CampaignProblem.access }
        do {
            _ = try await user.getIDToken(forcingRefresh: true)
            if refreshAppCheck { _ = try await AppCheck.appCheck().token(forcingRefresh: true) }
        } catch { throw CampaignProblem.session }
        guard Auth.auth().currentUser?.uid == uid else { throw CampaignProblem.access }
    }

    private func verifyEditor(_ uid: String) async throws {
        guard Auth.auth().currentUser?.uid == uid, access.uid == uid, access.edit else {
            throw CampaignProblem.access
        }
        // Repeat only this read after refreshing the same identity. A write
        // with an unknown outcome must never create a second draft or upload.
        for attempt in 0...1 {
            do {
                let receipt = try await call("getCampaignActionSettings", ["verifyEditor": true], uid)
                // An older server returns the normal settings envelope. Its
                // registration and draft transactions still enforce edit access.
                guard receipt["editorVerified"] as? Bool == true ||
                    (receipt["editorVerified"] == nil && receipt["surface"] != nil && receipt["settings"] != nil)
                else { throw CampaignProblem.rejected }
                return
            } catch {
                let session = CampaignProblem.isSessionFailure(error)
                let denied = CampaignProblem.isDenied(error)
                if (error as? CampaignProblem) == .access { throw CampaignProblem.access }
                guard session || denied else { throw CampaignProblem.verificationFailed }
                guard attempt == 0 else {
                    throw session ? CampaignProblem.session : CampaignProblem.draftDenied
                }
                guard Auth.auth().currentUser?.uid == uid, access.uid == uid else { throw CampaignProblem.access }
                try await renewCredentials(for: uid, refreshAppCheck: session)
            }
        }
    }

    private func upload(_ bytes: Data, _ uid: String, cardID: String) async throws -> String {
        guard Auth.auth().currentUser?.uid == uid else { throw CampaignProblem.access }
        if let pendingUpload, pendingUpload.owner == uid, pendingUpload.card == cardID, pendingUpload.bytes == bytes {
            if pendingUpload.registered { return pendingUpload.asset }
            return try await register(pendingUpload.asset, uid: uid)
        }
        let id = "asset_" + UUID().uuidString
        let path = "campaign-assets/\(uid)/\(id)/banner.jpg"
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let _: Void = try await withCheckedThrowingContinuation { continuation in
            Storage.storage().reference().child(path).putData(bytes, metadata: metadata) { result, error in
                if let error {
                    let issue: CampaignProblem = CampaignProblem.isSessionFailure(error) ? .session :
                        (CampaignProblem.isDenied(error) ? .uploadDenied : .uploadFailed)
                    continuation.resume(throwing: issue)
                } else if result != nil { continuation.resume(returning: ()) }
                else { continuation.resume(throwing: CampaignProblem.photo) }
            }
        }
        guard access.uid == uid, access.edit, Auth.auth().currentUser?.uid == uid else { throw CampaignProblem.access }
        pendingUpload = (uid, cardID, bytes, id, false)
        return try await register(id, uid: uid)
    }

    private func register(_ id: String, uid: String) async throws -> String {
        let path = "campaign-assets/\(uid)/\(id)/banner.jpg"
        let receipt: BannerDocument
        do {
            receipt = try await call("saveCampaignAsset", ["assetId": id, "storagePath": path], uid)
        } catch {
            let failure = error as NSError
            if pendingUpload?.asset == id, failure.domain == FunctionsErrorDomain,
               [FunctionsErrorCode.notFound, .failedPrecondition, .alreadyExists].contains(where: { $0.rawValue == failure.code }) {
                pendingUpload = nil
            }
            if CampaignProblem.isSessionFailure(error) { throw CampaignProblem.session }
            if CampaignProblem.isDenied(error) { throw CampaignProblem.registrationDenied }
            if error is CampaignProblem { throw error }
            if failure.domain == FunctionsErrorDomain, failure.code == FunctionsErrorCode.failedPrecondition.rawValue {
                throw CampaignProblem.photo
            }
            throw CampaignProblem.registrationFailed
        }
        guard receipt.bcString("assetId") == id, receipt.bcString("status") == "approved" else {
            throw CampaignProblem.photo
        }
        if pendingUpload?.asset == id { pendingUpload?.registered = true }
        return id
    }

    func perform(_ change: CampaignCommand, reason: String = "", review: CampaignDelivery? = nil) async throws {
        guard access.view, !saving, !loading, failure == nil else { throw CampaignProblem.rejected }
        let uid = access.uid
        saving = true
        defer { saving = false }
        switch change {
        case .save(var card, let photo):
            guard access.edit, card.editable, card.issue(hasPhoto: photo != nil) == nil else { throw CampaignProblem.invalid }
            var sentDraft = false
            do {
                try await verifyEditor(uid)
                try Task.checkCancellation()
                if let photo { card.assetID = try await upload(photo, uid, cardID: card.id) }
                try Task.checkCancellation()
                guard access.uid == uid, access.edit else { throw CampaignProblem.access }
                sentDraft = true
                let response = try await call("saveCampaignDraft",
                    ["card": card.payload, "expectedRevision": card.revision], uid)
                let saved = response.bcMap("card")
                guard saved.bcString("id") == card.id, saved.bcString("status") == "draft",
                      card.revision < Int.max, saved.bcInt("revision", -1) == card.revision + 1 else {
                    throw CampaignProblem.draftUnconfirmed
                }
            } catch {
                let issue: CampaignProblem
                if sentDraft, (error as? CampaignProblem) == .rejected { issue = .draftUnconfirmed }
                else if let known = error as? CampaignProblem { issue = known }
                else if CampaignProblem.isSessionFailure(error) { issue = .session }
                else if CampaignProblem.isDenied(error) { issue = .draftDenied }
                else {
                    let failure = error as NSError
                    if sentDraft, failure.domain == FunctionsErrorDomain,
                       [FunctionsErrorCode.unknown, .deadlineExceeded, .internal, .unavailable].contains(where: { $0.rawValue == failure.code }) {
                        throw CampaignProblem.draftUnconfirmed
                    }
                    throw error
                }
                switch issue {
                case .uploadDenied, .registrationDenied, .draftDenied:
                    if let current = try? await Self.permissions(uid), access.uid == uid, Auth.auth().currentUser?.uid == uid {
                        if !current.edit { notice = CampaignProblem.message(issue) }
                        access = current
                        if !current.edit { pendingUpload = nil; unfinished = nil }
                        if !current.view { cards = []; settings = nil }
                    }
                default: break
                }
                throw issue
            }
            if unfinished?.draft.id == card.id { unfinished = nil }
            if pendingUpload?.card == card.id { pendingUpload = nil }
        case .publish(let card), .pause(let card), .archive(let card):
            guard access.publish else { throw CampaignProblem.access }
            var data: BannerDocument = ["campaignId": card.id, "expectedRevision": card.revision, "reason": reason.bcTrim]
            let name: String
            if case .publish = change {
                guard access.mayPublish(card) else { throw CampaignProblem.access }
                guard let review, review.campaignID == card.id, review.revision == card.revision,
                      review.canDeliver else { throw CampaignProblem.rejected }
                data["reviewedFallback"] = review.usedFallback
                data["settingsRevision"] = review.settingsRevision
                data["collectionItems"] = true
                name = "publishCampaignCard"
            } else {
                name = "changeCampaignCardStatus"
                if case .pause = change { data["status"] = "paused" } else { data["status"] = "archived" }
            }
            let response = try await call(name, data, uid)
            guard response.bcString("cardId") == card.id else { throw CampaignProblem.rejected }
        case .reorder(let items):
            guard access.publish, !partial, !items.isEmpty else { throw CampaignProblem.access }
            let revisions = Dictionary(items.map { ($0.id, $0.revision) }, uniquingKeysWith: { first, _ in first })
            let response = try await call("reorderCampaignCards",
                ["campaignIds": items.map(\.id), "expectedRevisions": revisions, "complete": true, "reason": reason.bcTrim], uid)
            guard response.bcStrings("campaignIds") == items.map(\.id) else { throw CampaignProblem.rejected }
        case .settings(let config):
            guard access.settings, config.valid else { throw CampaignProblem.invalid }
            let response = try await call("updateCampaignSettings", config.payload, uid)
            guard response["surface"] != nil else { throw CampaignProblem.rejected }
        }
        await refresh()
        if Auth.auth().currentUser?.uid == uid { notice = bc(failure == nil ? "saved" : "savedRefreshFailed") }
    }
}

struct PreparedCampaignImage: Sendable {
    let jpeg: Data
    let cropped: Bool
    let width: Int
    let height: Int
}

enum CampaignImage {
    static func prepare(_ bytes: Data) throws -> PreparedCampaignImage {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { throw CampaignProblem.photo }
        // Account for rotation before choosing a downsampling bound. A tall
        // photo should not lose its usable width just because it is tall.
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let pixelWidth = info?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let pixelHeight = info?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let rotated = (info?[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        let orientedWidth = rotated ? pixelHeight : pixelWidth
        let orientedHeight = rotated ? pixelWidth : pixelHeight
        guard orientedWidth >= 960 && orientedHeight >= 540 else { throw CampaignProblem.photo }
        let maxPixels = min(4096, max(1920, Int(ceil(1920 * Double(orientedHeight) / Double(orientedWidth)))))
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true]
        guard let input = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CampaignProblem.photo
        }
        let units = min(120, input.width / 16, input.height / 9)
        guard units >= 60 else { throw CampaignProblem.photo }
        let width = units * 16, height = units * 9
        let rect = CGRect(x: (input.width - width) / 2, y: (input.height - height) / 2, width: width, height: height)
        guard let image = input.cropping(to: rect) else { throw CampaignProblem.photo }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CampaignProblem.photo
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(destination), output.length <= 5 * 1024 * 1024 else { throw CampaignProblem.photo }
        return PreparedCampaignImage(jpeg: output as Data, cropped: width != input.width || height != input.height,
                                     width: width, height: height)
    }
}
