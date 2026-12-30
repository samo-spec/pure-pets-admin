// Campaign Studio • permission snapshots, revision-checked writes and media intake
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
@preconcurrency import FirebaseAuth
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

enum CampaignProblem: Error {
    case access, invalid, photo, rejected
    static func message(_ error: Error) -> String {
        if let issue = error as? CampaignProblem {
            switch issue {
            case .access: return bc("noAccess")
            case .invalid: return bc("invalid")
            case .photo: return bc("badImage")
            case .rejected: return bc("unavailable")
            }
        }
        let failure = error as NSError
        guard failure.domain == FunctionsErrorDomain else { return bc("unavailable") }
        switch FunctionsErrorCode(rawValue: failure.code) {
        case .permissionDenied, .unauthenticated: return bc("noAccess")
        case .aborted, .alreadyExists: return bc("conflict")
        case .failedPrecondition: return bc("blocked")
        case .invalidArgument: return bc("invalid")
        default: return bc("unavailable")
        }
    }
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
    @Published var notice: String?
    private var generation = UUID()
    private var accountListener: AuthStateDidChangeListenerHandle?

    func start() {
        guard accountListener == nil else { return }
        accountListener = Auth.auth().addStateDidChangeListener { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.accountListener != nil else { return }
                self.generation = UUID()
                self.reset()
                await self.refresh()
            }
        }
    }

    func stop() {
        if let accountListener { Auth.auth().removeStateDidChangeListener(accountListener) }
        accountListener = nil
        generation = UUID()
    }

    private func reset() {
        access = CampaignAccess()
        cards = []
        settings = nil
        partial = false
        notice = nil
        failure = nil
    }

    private func permissions(_ uid: String) async throws -> CampaignAccess {
        try await withCheckedThrowingContinuation { continuation in
            PPStaffAuth.shared().refreshCurrentStaff { staff, error in
                if let error { continuation.resume(throwing: error); return }
                guard let staff, staff.uid == uid, staff.isActive() else {
                    continuation.resume(throwing: CampaignProblem.access)
                    return
                }
                func global(_ key: String) -> Bool {
                    staff.hasPermission(key) && (staff.authorizationMode == "enforced"
                        ? staff.authorizationGlobalPermissions.contains(key) : staff.hasGlobalScope())
                }
                let view = global(kStaffPermCampaignsView)
                continuation.resume(returning: CampaignAccess(uid: uid, view: view,
                    edit: view && global(kStaffPermCampaignsEdit),
                    publish: view && global(kStaffPermCampaignsPublish),
                    settings: view && global(kStaffPermCampaignsSettings),
                    groups: staff.hasPermission(kStaffPermBannersManage)))
            }
        }
    }

    func refresh() async {
        let attempt = UUID()
        generation = attempt
        loading = true
        failure = nil
        defer { if generation == attempt { loading = false } }
        guard let uid = Auth.auth().currentUser?.uid else { reset(); failure = bc("noAccess"); return }
        if access.uid != uid { reset() }
        do {
            let rights = try await permissions(uid)
            guard generation == attempt, Auth.auth().currentUser?.uid == uid else { return }
            access = rights
            if !rights.view {
                cards = []
                settings = nil
                if !rights.groups { failure = bc("noAccess") }
                return
            }
            async let rows = requestData("listCampaignCards", [:], uid: uid)
            async let info = requestData("getCampaignActionSettings", [:], uid: uid)
            let result = try await rows
            let config = try? await info
            guard generation == attempt, Auth.auth().currentUser?.uid == uid else { return }
            guard let documents = try decode(result)["cards"] as? [BannerDocument] else { throw CampaignProblem.rejected }
            let decoded = documents.compactMap(BannerCampaign.init)
            partial = decoded.count != documents.count || documents.count >= 200
            cards = decoded
            settings = nil
            if let config, let data = try? decode(config), data["surface"] != nil, data["settings"] != nil {
                settings = BannerSettings(data)
            }
        } catch {
            guard generation == attempt else { return }
            if error is CampaignProblem || (error as NSError).code == FunctionsErrorCode.permissionDenied.rawValue {
                reset()
            }
            failure = CampaignProblem.message(error)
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

    func test(_ action: BannerAction) async throws -> Bool {
        guard access.edit, action.isValid else { throw CampaignProblem.invalid }
        let doc = try await call("testCampaignAction", ["action": action.payload, "collectionItems": true], access.uid)
        guard let result = doc["eligible"] as? Bool else { throw CampaignProblem.rejected }
        return result
    }

    func imports() async throws -> [BannerCampaign] {
        let uid = access.uid
        guard access.groups, access.edit, Auth.auth().currentUser?.uid == uid else { throw CampaignProblem.access }
        let snapshot = try await Firestore.firestore().collection("MainBannersViewsCol").getDocuments()
        guard access.uid == uid, Auth.auth().currentUser?.uid == uid else { throw CampaignProblem.access }
        let children = snapshot.documents.flatMap { $0.data()["ChildsPannersModels"] as? [BannerDocument] ?? [] }
        return children.map { item in
            var copy = BannerCampaign()
            copy.ar.title = item.bcString("titleTextAr")
            copy.ar.subtitle = item.bcString("descTextAr")
            copy.en.title = item.bcString("titleTextEn")
            copy.en.subtitle = item.bcString("descTextEn")
            copy.position = cards.count + 1
            let target = item.bcString("pannerOnTapValue")
            switch item.bcInt("pannerOnTapAction", -1) {
            case 0: copy.action.kind = .accessory; copy.action.target = target
            case 1: copy.action.kind = .ad; copy.action.target = target
            case 2: copy.action.kind = .web; copy.action.url = target
            case 4: copy.action.kind = .whatsapp; copy.action.phone = target
            default: copy.action.screen = ""
            }
            return copy
        }
    }

    private func upload(_ bytes: Data, _ uid: String) async throws -> String {
        guard Auth.auth().currentUser?.uid == uid else { throw CampaignProblem.access }
        let id = "asset_" + UUID().uuidString
        let path = "campaign-assets/\(uid)/\(id)/banner.jpg"
        let metadata = StorageMetadata()
        metadata.contentType = "image/jpeg"
        let _: Void = try await withCheckedThrowingContinuation { continuation in
            Storage.storage().reference().child(path).putData(bytes, metadata: metadata) { result, error in
                if let error { continuation.resume(throwing: error) }
                else if result != nil { continuation.resume(returning: ()) }
                else { continuation.resume(throwing: CampaignProblem.photo) }
            }
        }
        let receipt = try await call("saveCampaignAsset", ["assetId": id, "storagePath": path], uid)
        guard receipt.bcString("assetId") == id, receipt.bcString("status") == "approved" else {
            throw CampaignProblem.photo
        }
        return id
    }

    func perform(_ change: CampaignCommand, reason: String = "") async throws {
        guard access.view, !saving, !loading, failure == nil else { throw CampaignProblem.rejected }
        let uid = access.uid
        saving = true
        defer { saving = false }
        switch change {
        case .save(var card, let photo):
            guard access.edit, card.editable, card.issue(hasPhoto: photo != nil) == nil else { throw CampaignProblem.invalid }
            if let photo { card.assetID = try await upload(photo, uid) }
            let response = try await call("saveCampaignDraft",
                ["card": card.payload, "expectedRevision": card.revision], uid)
            guard response.bcMap("card").bcString("id") == card.id else { throw CampaignProblem.rejected }
        case .publish(let card), .pause(let card), .archive(let card):
            guard access.publish else { throw CampaignProblem.access }
            var data: BannerDocument = ["campaignId": card.id, "expectedRevision": card.revision, "reason": reason.bcTrim]
            let name: String
            if case .publish = change {
                guard access.mayPublish(card) else { throw CampaignProblem.access }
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
                ["campaignIds": items.map(\.id), "expectedRevisions": revisions, "reason": reason.bcTrim], uid)
            guard response.bcStrings("campaignIds") == items.map(\.id) else { throw CampaignProblem.rejected }
        case .settings(let config):
            guard access.settings, config.valid else { throw CampaignProblem.invalid }
            let response = try await call("updateCampaignSettings", config.payload, uid)
            guard response["surface"] != nil else { throw CampaignProblem.rejected }
        }
        notice = bc("saved")
        await refresh()
    }
}

enum CampaignImage {
    static func jpeg(_ bytes: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { throw CampaignProblem.photo }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 1920, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width >= 960, image.height >= 540,
              abs(Double(image.width) / Double(image.height) - 16.0 / 9.0) <= 0.10 else { throw CampaignProblem.photo }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CampaignProblem.photo
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(destination), output.length <= 5 * 1024 * 1024 else { throw CampaignProblem.photo }
        return output as Data
    }
}
