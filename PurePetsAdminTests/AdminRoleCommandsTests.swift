import XCTest
@testable import PurePetsAdmin

final class AdminRoleCommandsTests: XCTestCase {
    private func role(builtIn: Bool = true, overrideID: String? = nil) -> PlatformRoleModel {
        let key = builtIn ? "viewer" : (overrideID ?? "custom_desk1234")
        return PlatformRoleModel(
            id: key, key: key, titleAr: "المكتب", titleEn: "Desk", descAr: "", descEn: "",
            rank: 15, clearanceTier: .tier4, isBuiltIn: builtIn, iconName: "eye.fill",
            accentHex: nil, permissions: ["dashboard.view"], assignedStaffUids: [],
            revision: 3, isModifiedBuiltIn: overrideID != nil,
            overrideDocumentId: overrideID, builtInOverrideKey: overrideID == nil ? nil : "viewer"
        )
    }

    private var draft: RoleRankEditorData {
        RoleRankEditorData(titleAr: "", titleEn: " Desk ", descAr: "", descEn: "Help",
                           rank: 15, tier: .tier4, iconName: "eye.fill", accentHex: "#2563EB",
                           permissions: ["pos.credit_terms.issue", "dashboard.view"])
    }

    private func rights(create: Bool = false, update: Bool = false, delete: Bool = false) throws -> AdminRoleAccess {
        let caps: [String: Any] = [
            "create": create, "update": update, "delete": delete,
            "maximumPermissions": 1, "grantablePermissions": ["dashboard.view", "reports.view"]
        ]
        return try XCTUnwrap(AdminRoleAccess(response: ["ok": true, "roleCapabilities": caps] as [String: Any]))
    }

    func testOwnerTemplateMatchesTheServerCatalogWithoutAddingManagementActions() throws {
        let roles = PlatformRoleModel.builtInFoundationRoles()
        let owner = try XCTUnwrap(roles.first { $0.key == "owner" })
        XCTAssertTrue(owner.permissions.contains("iam.role.create"))
        XCTAssertTrue(owner.permissions.isDisjoint(with: ["iam.role.update", "iam.role.delete", "iam.binding.grant"]))
        XCTAssertFalse(owner.canResetToDefault)
    }

    func testResolveBeforeCheckingAccess() throws {
        let create = try rights(create: true)
        let edit = try rights(update: true)
        let newRole = AdminRoleSave(nil)
        let customize = AdminRoleSave(role())
        let existing = AdminRoleSave(role(builtIn: false))
        XCTAssertEqual(newRole, .newRole)
        XCTAssertEqual(customize, .customize(source: "viewer"))
        XCTAssertEqual(existing, .update(id: "custom_desk1234", revision: 3, customization: false))
        for operation in [newRole, customize] {
            XCTAssertTrue(create.permits(operation))
            XCTAssertFalse(edit.permits(operation))
            XCTAssertEqual(operation.callable, "createStaffRole")
            XCTAssertEqual(operation.command(draft)["expectedRevision"] as? Int, 0)
        }
        XCTAssertNil(newRole.command(draft)["builtInOverrideKey"])
        XCTAssertEqual(customize.command(draft)["builtInOverrideKey"] as? String, "viewer")
        XCTAssertNil(customize.command(draft)["roleId"]) // Server derives the ID from caller and command.
        XCTAssertFalse(create.permits(existing))
        XCTAssertTrue(edit.permits(existing))
        XCTAssertFalse(edit.delete)
        XCTAssertTrue(try rights(delete: true).delete)
    }

    func testExistingCustomizationUsesOriginalIdentifierAndRevision() throws {
        let id = "custom_override_viewer_0123456789"
        for builtIn in [false, true] {
            let model = role(builtIn: builtIn, overrideID: id)
            let operation = AdminRoleSave(model)
            XCTAssertEqual(operation, .update(id: id, revision: 3, customization: true))
            XCTAssertEqual(operation.callable, "updateStaffRole")
            XCTAssertEqual(operation.command(draft)["roleId"] as? String, id)
            XCTAssertEqual(operation.command(draft)["expectedRevision"] as? Int, 3)
            XCTAssertNil(operation.command(draft)["builtInOverrideKey"])
            XCTAssertFalse(try rights(create: true).permits(operation))
            XCTAssertTrue(try rights(update: true).permits(operation))
            XCTAssertTrue(model.canResetToDefault)
        }
        XCTAssertFalse(role().canResetToDefault)
    }

    func testNoRoleLabelFallbackOrUnapprovedPermission() throws {
        for name in ["owner", "admin", "super_admin"] {
            XCTAssertNil(AdminRoleAccess(response: ["role": name, "isAdmin": true] as [String: Any]))
        }
        XCTAssertNil(AdminRoleAccess(response: ["ok": true, "roleCapabilities": ["create": true]] as [String: Any]))
        let denied = try rights()
        XCTAssertFalse(denied.permits(.newRole))
        XCTAssertFalse(denied.permits(AdminRoleSave(role())))
        XCTAssertFalse(denied.permits(AdminRoleSave(role(builtIn: false))))
        XCTAssertFalse(denied.delete)
        let create = try rights(create: true)
        XCTAssertTrue(create.accepts(["dashboard.view"]))
        XCTAssertFalse(create.accepts([]))
        XCTAssertFalse(create.accepts(["iam.root.assign"]))
        XCTAssertFalse(create.accepts(["dashboard.view", "reports.view"]))
    }

    func testIdenticalNormalizedRetryReusesEntireCommand() {
        var attempt = AdminRoleAttempt()
        let operation = AdminRoleSave(role())
        let first = attempt.prepare(draft, for: operation)
        XCTAssertFalse(first.idempotencyKey.isEmpty)
        XCTAssertEqual(first.titleAr, "Desk")
        XCTAssertEqual(first.descAr, "Help")
        var edited = draft
        edited.titleEn = "Desk"
        edited.permissions = ["dashboard.view", "pos.credit.issue"]
        let retry = attempt.prepare(edited, for: operation)
        XCTAssertEqual(retry, first)
        XCTAssertEqual(operation.command(retry)["permissions"] as? [String], ["dashboard.view", "pos.credit.issue"])
        XCTAssertEqual(operation.command(first) as NSDictionary, operation.command(retry) as NSDictionary)
        edited.descEn = "Changed"
        let changed = attempt.prepare(edited, for: operation)
        XCTAssertNotEqual(changed.idempotencyKey, first.idempotencyKey)
        let target = attempt.prepare(edited, for: .update(id: "custom_desk1234", revision: 1, customization: false))
        XCTAssertNotEqual(changed.idempotencyKey, target.idempotencyKey)
        let newer = attempt.prepare(edited, for: .update(id: "custom_desk1234", revision: 2, customization: false))
        XCTAssertNotEqual(newer.idempotencyKey, target.idempotencyKey)
    }

    func testErrorsUseLocalKeysAndLeaveOriginalDraftAvailableForRetry() {
        let operation = AdminRoleSave(role())
        var attempt = AdminRoleAttempt()
        let first = attempt.prepare(draft, for: operation)
        let denied = NSError(domain: "com.firebase.functions", code: 7,
                             userInfo: [NSLocalizedDescriptionKey: "Missing required permission: iam.role.create"])
        XCTAssertEqual(AdminRoleNotice.key(for: denied, denied: operation.deniedKey), "RoleRank_Denied_Customize")
        XCTAssertEqual(AdminRoleNotice.key(for: denied, denied: AdminRoleSave.newRole.deniedKey), "RoleRank_Denied_Create")
        XCTAssertEqual(AdminRoleNotice.key(for: denied, denied: AdminRoleSave(role(builtIn: false)).deniedKey),
                       "RoleRank_Denied_Update")
        XCTAssertEqual(AdminRoleNotice.key(for: URLError(.timedOut), denied: operation.deniedKey), "RoleRank_Network")
        XCTAssertEqual(attempt.prepare(draft, for: operation), first)
    }
}
