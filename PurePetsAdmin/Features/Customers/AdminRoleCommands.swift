import Foundation
import FirebaseFunctions

/// Derived from the same global checks as the IAM commands. Never infer these
/// permissions from an administrator label or from the role being edited.
public struct AdminRoleAccess: Equatable, Sendable {
    let create: Bool
    let update: Bool
    let delete: Bool
    let grantable: Set<String>
    let limit: Int

    init?(response: Any?) {
        guard let envelope = response as? [String: Any], envelope["ok"] as? Bool == true,
              let rights = envelope["roleCapabilities"] as? [String: Any],
              let create = rights["create"] as? Bool,
              let update = rights["update"] as? Bool,
              let delete = rights["delete"] as? Bool,
              let grantable = rights["grantablePermissions"] as? [String],
              let limit = rights["maximumPermissions"] as? Int, limit > 0 else { return nil }
        self.create = create
        self.update = update
        self.delete = delete
        self.grantable = Set(grantable)
        self.limit = limit
    }

    func permits(_ operation: AdminRoleSave) -> Bool {
        switch operation {
        case .newRole, .customize: return create
        case .update: return update
        }
    }

    func accepts(_ permissions: Set<String>) -> Bool {
        !permissions.isEmpty && permissions.count <= limit && permissions.isSubset(of: grantable)
    }
}

enum AdminRoleSave: Equatable, Sendable {
    case newRole
    case customize(source: String)
    case update(id: String, revision: Int, customization: Bool)

    init(_ role: PlatformRoleModel?) {
        guard let role else { self = .newRole; return }
        if let overrideID = role.overrideDocumentId, !overrideID.isEmpty {
            self = .update(id: overrideID, revision: role.revision, customization: true)
        } else if role.isBuiltIn {
            self = .customize(source: role.key)
        } else {
            self = .update(id: role.id, revision: role.revision, customization: false)
        }
    }

    var callable: String {
        switch self {
        case .newRole, .customize: return "createStaffRole"
        case .update: return "updateStaffRole"
        }
    }

    var titleKey: String {
        switch self {
        case .newRole: return "RoleRank_Editor_Create_Title"
        case .customize: return "RoleRank_Customize"
        case .update: return "RoleRank_Editor_Edit_Title"
        }
    }

    var deniedKey: String {
        switch self {
        case .newRole: return "RoleRank_Denied_Create"
        case .customize: return "RoleRank_Denied_Customize"
        case .update: return "RoleRank_Denied_Update"
        }
    }

    func command(_ draft: RoleRankEditorData) -> [String: Any] {
        var data: [String: Any] = [
            "name": ["ar": draft.titleAr, "en": draft.titleEn],
            "description": ["ar": draft.descAr, "en": draft.descEn],
            "rank": draft.rank, "securityLevel": draft.tier.rawValue,
            "iconName": draft.iconName, "accentHex": draft.accentHex,
            "permissions": draft.permissions.sorted(),
            "expectedRevision": 0, "idempotencyKey": draft.idempotencyKey
        ]
        switch self {
        case .newRole:
            data["reason"] = "admin_role_rank_custom_role_create"
        case .customize(let source):
            // Infra derives the same role ID from caller and command key on replay.
            data["builtInOverrideKey"] = source
            data["reason"] = "admin_role_rank_builtin_override_create"
        case .update(let id, let revision, let customization):
            data["roleId"] = id
            data["expectedRevision"] = revision
            data["reason"] = customization ? "admin_role_rank_builtin_override_update" : "admin_role_rank_custom_role_update"
        }
        return data
    }
}

extension RoleRankEditorData {
    static func canonicalPermissions(_ keys: Set<String>) -> Set<String> {
        Set(keys.map { key -> String in
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            switch trimmed {
            case "pos.credit_terms.issue": return "pos.credit.issue"
            case "pos.credit_terms.approve": return "pos.credit.approve"
            case "hotel.manage": return "hotel.reservations.manage"
            default: return trimmed
            }
        }.filter { !$0.isEmpty })
    }

    func normalized() -> Self {
        var value = self
        value.titleAr = titleAr.trimmingCharacters(in: .whitespacesAndNewlines)
        value.titleEn = titleEn.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.titleAr.isEmpty { value.titleAr = value.titleEn }
        if value.titleEn.isEmpty { value.titleEn = value.titleAr }
        value.descAr = descAr.trimmingCharacters(in: .whitespacesAndNewlines)
        value.descEn = descEn.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.descAr.isEmpty { value.descAr = value.descEn }
        if value.descEn.isEmpty { value.descEn = value.descAr }
        value.permissions = Self.canonicalPermissions(permissions)
        return value
    }
}

/// Lives with the draft. A lost response can be retried, while a deliberate
/// change to the target, revision or normalized fields starts another command.
struct AdminRoleAttempt {
    private var lastOperation: AdminRoleSave?
    private var lastDraft: RoleRankEditorData?

    init() {}

    mutating func prepare(_ draft: RoleRankEditorData, for operation: AdminRoleSave) -> RoleRankEditorData {
        var next = draft.normalized()
        next.idempotencyKey = lastDraft?.idempotencyKey ?? ""
        if lastOperation == operation, let previous = lastDraft, previous == next { return previous }
        next.idempotencyKey = UUID().uuidString
        lastDraft = next
        lastOperation = operation
        return next
    }
}

enum AdminRoleNotice {
    static func key(for error: Error, denied: String) -> String {
        let failure = error as NSError
        if failure.domain == NSURLErrorDomain { return "RoleRank_Network" }
        let code = failure.code
        switch code {
        case FunctionsErrorCode.permissionDenied.rawValue:
            if let details = failure.userInfo[FunctionsErrorDetailsKey] as? [String: Any],
               details["reason"] as? String == "role_permission_not_grantable" {
                return "RoleRank_ReviewPermissions"
            }
            return denied
        case FunctionsErrorCode.unauthenticated.rawValue: return "RoleRank_SignIn"
        case FunctionsErrorCode.aborted.rawValue, FunctionsErrorCode.notFound.rawValue: return "RoleRank_Changed"
        case FunctionsErrorCode.alreadyExists.rawValue: return "RoleRank_Conflict"
        case FunctionsErrorCode.unavailable.rawValue, FunctionsErrorCode.deadlineExceeded.rawValue:
            return "RoleRank_Network"
        case FunctionsErrorCode.invalidArgument.rawValue, FunctionsErrorCode.resourceExhausted.rawValue:
            return "RoleRank_InvalidDraft"
        case FunctionsErrorCode.failedPrecondition.rawValue:
            return denied == "RoleRank_Denied_Delete" ? "RoleRank_RetireBlocked" : "RoleRank_Changed"
        default: return "RoleRank_Save_Failed"
        }
    }
}
