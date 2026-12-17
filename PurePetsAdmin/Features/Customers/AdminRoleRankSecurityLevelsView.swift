//
//  AdminRoleRankSecurityLevelsView.swift
//  PurePetsAdmin
//
//  NextGen V6 Sovereign Role Rank & Security Clearance Matrix.
//  Category-defining access governance, numerical command hierarchy,
//  multi-tier clearance levels, live staff distribution, and audit logging.
//

import SwiftUI
import FirebaseFirestore
import FirebaseAuth
import FirebaseFunctions

// MARK: - 1. Security Clearance Tier Definition

public enum SecurityClearanceTier: String, CaseIterable, Identifiable, Sendable {
    case tier1 = "tier_1"
    case tier2 = "tier_2"
    case tier3 = "tier_3"
    case tier4 = "tier_4"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tier1:
            return Language.get("RoleRank_Tier_1", alter: "الرتبة السيادية العليا • Tier 1")
        case .tier2:
            return Language.get("RoleRank_Tier_2", alter: "قيادة العمليات التنفيذية • Tier 2")
        case .tier3:
            return Language.get("RoleRank_Tier_3", alter: "الخدمات والدعم الميداني • Tier 3")
        case .tier4:
            return Language.get("RoleRank_Tier_4", alter: "الرصد والمراقبة المقيدة • Tier 4")
        }
    }

    public var shortName: String {
        switch self {
        case .tier1: return "Tier 1 — Sovereign"
        case .tier2: return "Tier 2 — Directorate"
        case .tier3: return "Tier 3 — Field Ops"
        case .tier4: return "Tier 4 — Observers"
        }
    }

    public var shortTitle: String {
        shortName
    }

    public var localizedDescription: String {
        switch self {
        case .tier1:
            return Language.isRTL()
                ? "سلطة سيادية عليا تشمل الهيكلة المالية وإدارة النظام والسياسات الأمنية"
                : "Supreme sovereign authority, financial root control, and core platform governance"
        case .tier2:
            return Language.isRTL()
                ? "قيادة وإشراف تنفيذي على العمليات المتعددة والمخزون والخزينة والتوصيل"
                : "Directorate leadership over operations, branch stores, inventory & payments"
        case .tier3:
            return Language.isRTL()
                ? "تنفيذ الخدمات التشغيلية المباشرة والدعم الفني ونقاط البيع ومناولة المستودع"
                : "Direct customer service, POS cashier desks, logistics, and field support"
        case .tier4:
            return Language.isRTL()
                ? "رصد القياسات التشغيلية والتقارير دون أي صلاحيات لإجراء تعديلات"
                : "Read-only telemetry, operational observation, and restricted audit view"
        }
    }

    public var defaultRankFloor: Int {
        switch self {
        case .tier1: return 90
        case .tier2: return 65
        case .tier3: return 30
        case .tier4: return 1
        }
    }

    public var primaryColor: Color {
        switch self {
        case .tier1: return Color(red: 0.82, green: 0.12, blue: 0.28) // Royal Crimson
        case .tier2: return Color(red: 0.12, green: 0.52, blue: 0.88) // Electric Sapphire
        case .tier3: return Color(red: 0.12, green: 0.72, blue: 0.52) // Vivid Emerald
        case .tier4: return Color(red: 0.48, green: 0.54, blue: 0.64) // Steel Slate
        }
    }

    public var secondaryColor: Color {
        switch self {
        case .tier1: return Color(red: 0.95, green: 0.75, blue: 0.25) // Imperial Gold
        case .tier2: return Color(red: 0.25, green: 0.72, blue: 0.98) // Cyan Frost
        case .tier3: return Color(red: 0.55, green: 0.35, blue: 0.92) // Purple Orchid
        case .tier4: return Color(red: 0.65, green: 0.70, blue: 0.78) // Muted Ash
        }
    }

    public var iconName: String {
        switch self {
        case .tier1: return "crown.fill"
        case .tier2: return "shield.checkered"
        case .tier3: return "person.badge.shield.checkmark.fill"
        case .tier4: return "eye.fill"
        }
    }

    public static func tierForRank(_ rank: Int) -> SecurityClearanceTier {
        if rank >= 90 { return .tier1 }
        if rank >= 65 { return .tier2 }
        if rank >= 30 { return .tier3 }
        return .tier4
    }
}

// MARK: - 2. Canonical Platform Permission Catalog (18 Modules)

public struct SecurityPermissionItem: Identifiable, Hashable, Sendable {
    public var id: String { key }
    public let key: String
    public let titleAr: String
    public let titleEn: String
    public let moduleKey: String
    public let isHighRisk: Bool

    public var localizedTitle: String {
        Language.isRTL() ? titleAr : titleEn
    }
}

public struct SecurityPermissionModule: Identifiable, Hashable, Sendable {
    public var id: String { key }
    public let key: String
    public let titleAr: String
    public let titleEn: String
    public let icon: String
    public let permissions: [SecurityPermissionItem]

    public var localizedTitle: String {
        Language.isRTL() ? titleAr : titleEn
    }
}

public final class SecurityPermissionCatalog: @unchecked Sendable {
    public static let shared = SecurityPermissionCatalog()

    public let modules: [SecurityPermissionModule]
    public let allPermissions: [SecurityPermissionItem]
    public let totalPermissionsCount: Int

    /// Permission identities and bilingual labels come from Infra's generated
    /// catalog. Displaying a choice never grants it; the IAM command authorizes
    /// the submitted role snapshot independently.
    private static func canonicalPermissionItems(_ keys: [String], moduleKey: String) -> [SecurityPermissionItem] {
        guard let module = PPStaffPermissionModules().first(where: { ($0["key"] as? String) == moduleKey }),
              let actions = module["actions"] as? [[String: Any]] else { return [] }
        return keys.compactMap { key in
            guard let action = actions.first(where: { ($0["key"] as? String) == key }),
                  let ar = action["labelAr"] as? String, !ar.isEmpty,
                  let en = action["labelEn"] as? String, !en.isEmpty else { return nil }
            let risk = action["riskTier"] as? String
            return SecurityPermissionItem(key: key, titleAr: ar, titleEn: en, moduleKey: moduleKey,
                                          isHighRisk: risk == "T3" || risk == "T4")
        }
    }

    private init() {
        let list: [SecurityPermissionModule] = [
            SecurityPermissionModule(
                key: "dashboard",
                titleAr: "لوحة التحكم المركزية",
                titleEn: "Central Dashboard",
                icon: "gauge.with.dots.needle.50percent",
                permissions: [
                    SecurityPermissionItem(key: "dashboard.view", titleAr: "عرض مؤشرات لوحة التحكم", titleEn: "View Dashboard Metrics", moduleKey: "dashboard", isHighRisk: false)
                ]
            ),
            SecurityPermissionModule(
                key: "staff",
                titleAr: "إدارة فريق العمل والصلاحيات",
                titleEn: "Staff & Access Control",
                icon: "person.2.badge.gearshape.fill",
                permissions: [
                    SecurityPermissionItem(key: "staff.view", titleAr: "عرض سجلات الموظفين", titleEn: "View Staff Roster", moduleKey: "staff", isHighRisk: false),
                    SecurityPermissionItem(key: "staff.manage", titleAr: "إدارة وتعيين وتعديل الموظفين والرتب", titleEn: "Manage Staff, Roles & Ranks", moduleKey: "staff", isHighRisk: true)
                ]
            ),
            SecurityPermissionModule(
                key: "users",
                titleAr: "حسابات العملاء والملفات",
                titleEn: "Customer Profiles & Accounts",
                icon: "person.crop.circle.badge.checkmark",
                permissions: [
                    SecurityPermissionItem(key: "users.view", titleAr: "عرض قائمة العملاء", titleEn: "View Customers", moduleKey: "users", isHighRisk: false),
                    SecurityPermissionItem(key: "users.manage", titleAr: "تعديل وتوثيق حسابات العملاء", titleEn: "Manage & Verify Customers", moduleKey: "users", isHighRisk: false),
                    SecurityPermissionItem(key: "users.block", titleAr: "حظر وإلغاء حظر العملاء", titleEn: "Block / Unblock Customers", moduleKey: "users", isHighRisk: true),
                    SecurityPermissionItem(key: "users.features.manage", titleAr: "إدارة ميزات الحسابات التجريبية", titleEn: "Manage Account Feature Flags", moduleKey: "users", isHighRisk: false),
                    SecurityPermissionItem(key: "users.restrictions.manage", titleAr: "فرض قيود أمنية على العملاء", titleEn: "Manage Security Restrictions", moduleKey: "users", isHighRisk: true)
                ]
            ),
            SecurityPermissionModule(
                key: "stock",
                titleAr: "المخزون والمنتجات والمستلزمات",
                titleEn: "Stock, Products & Inventory",
                icon: "cube.box.fill",
                permissions: [
                    SecurityPermissionItem(key: "stock.view", titleAr: "عرض مستويات المخزون والأسعار", titleEn: "View Stock & Pricing", moduleKey: "stock", isHighRisk: false),
                    SecurityPermissionItem(key: "stock.manage", titleAr: "تعديل الكميات والباركود والأسعار", titleEn: "Manage Quantities & Barcodes", moduleKey: "stock", isHighRisk: false),
                    SecurityPermissionItem(key: "stock.create", titleAr: "إضافة منتجات ومستلزمات جديدة", titleEn: "Create New Products", moduleKey: "stock", isHighRisk: false),
                    SecurityPermissionItem(key: "stock.delete", titleAr: "حذف المنتجات من الكتالوج", titleEn: "Delete Products", moduleKey: "stock", isHighRisk: true)
                ]
            ),
            SecurityPermissionModule(
                key: "listings",
                titleAr: "إعلانات البيع والتبني والحيوانات",
                titleEn: "Pet Listings & Adoptions",
                icon: "pawprint.fill",
                permissions: [
                    SecurityPermissionItem(key: "listings.view", titleAr: "عرض إعلانات المجتمع والتبني", titleEn: "View Pet Listings", moduleKey: "listings", isHighRisk: false),
                    SecurityPermissionItem(key: "listings.manage", titleAr: "تعديل وتفعيل إعلانات الحيوانات", titleEn: "Manage Pet Listings", moduleKey: "listings", isHighRisk: false),
                    SecurityPermissionItem(key: "listings.moderate", titleAr: "إجازة أو رفض وحذف الإعلانات المخالفة", titleEn: "Moderate & Remove Listings", moduleKey: "listings", isHighRisk: true)
                ]
            ),
            SecurityPermissionModule(
                key: "payments",
                titleAr: "الخزينة والمدفوعات والاسترداد",
                titleEn: "Treasury, Payments & Refunds",
                icon: "creditcard.fill",
                permissions: [
                    SecurityPermissionItem(key: "payments.view", titleAr: "عرض حركات الدفع والفواتير", titleEn: "View Transactions & Invoices", moduleKey: "payments", isHighRisk: false),
                    SecurityPermissionItem(key: "payments.manage", titleAr: "تسوية الحسابات المالية ونقاط البيع", titleEn: "Manage Financial Settlements", moduleKey: "payments", isHighRisk: true),
                    SecurityPermissionItem(key: "payments.refund", titleAr: "إصدار وتفويض استرداد المبالغ", titleEn: "Authorize & Issue Refunds", moduleKey: "payments", isHighRisk: true)
                ]
            ),
            SecurityPermissionModule(
                key: "delivery",
                titleAr: "العمليات اللوجستية والتوصيل",
                titleEn: "Logistics & Delivery Dispatch",
                icon: "box.truck.fill",
                permissions: [
                    SecurityPermissionItem(key: "delivery.view", titleAr: "عرض رحلات وتتبع الشحنات", titleEn: "View Delivery Shipments", moduleKey: "delivery", isHighRisk: false),
                    SecurityPermissionItem(key: "delivery.dispatch", titleAr: "جدولة وتعيين السائقين والمناديب", titleEn: "Dispatch & Assign Drivers", moduleKey: "delivery", isHighRisk: false),
                    SecurityPermissionItem(key: "delivery.override", titleAr: "التدخل السيادي وإعادة التوجيه", titleEn: "Sovereign Delivery Override", moduleKey: "delivery", isHighRisk: true),
                    SecurityPermissionItem(key: "delivery.cod.reconcile", titleAr: "تسوية مبالغ الدفع عند الاستلام (COD)", titleEn: "Reconcile Cash on Delivery", moduleKey: "delivery", isHighRisk: true)
                ] + Self.canonicalPermissionItems([
                    kStaffPermDeliveryTasksManage,
                    kStaffPermDeliveryAssign,
                    kStaffPermDeliveryDriverView,
                    kStaffPermDeliveryDriverManage,
                    kStaffPermDeliveryDriverManageAcceptance
                ], moduleKey: "delivery")
            ),
            SecurityPermissionModule(
                key: "pos",
                titleAr: "نقاط البيع والمبيعات المباشرة والآجل",
                titleEn: "Point of Sale (POS) & Customer Credit",
                icon: "cart.fill",
                permissions: [
                    SecurityPermissionItem(key: "pos.view", titleAr: "عرض شاشات البيع المباشر", titleEn: "View POS Screen", moduleKey: "pos", isHighRisk: false),
                    SecurityPermissionItem(key: "pos.sell", titleAr: "إجراء عمليات البيع وإصدار الفواتير", titleEn: "Execute Sales & Receipts", moduleKey: "pos", isHighRisk: false),
                    SecurityPermissionItem(key: "pos.sell.wholesale", titleAr: "إجراء مبيعات الجملة عبر نقطة البيع", titleEn: "Execute Wholesale POS Sales", moduleKey: "pos", isHighRisk: false),
                    SecurityPermissionItem(key: "pos.history", titleAr: "استعراض سجل مبيعات الصندوق", titleEn: "Review Register History", moduleKey: "pos", isHighRisk: false),
                    SecurityPermissionItem(key: "pos.credit.read", titleAr: "عرض مديونيات وحسابات العملاء الآجلة", titleEn: "View POS Customer Credit & Receivables", moduleKey: "pos", isHighRisk: false),
                    SecurityPermissionItem(key: "pos.credit_terms.manage", titleAr: "إدارة وتعديل سياسات وشروط البيع الآجل", titleEn: "Manage Credit Policies & Terms", moduleKey: "pos", isHighRisk: false),
                    SecurityPermissionItem(key: "pos.credit.issue", titleAr: "إصدار وتفويض البيع الآجل للعميل", titleEn: "Issue POS Customer Credit", moduleKey: "pos", isHighRisk: false),
                    SecurityPermissionItem(key: "pos.credit.approve", titleAr: "اعتماد استثناءات وشروط البيع الآجل", titleEn: "Approve Credit Exceptions & Limits", moduleKey: "pos", isHighRisk: true),
                    SecurityPermissionItem(key: "pos.credit.collect", titleAr: "تحصيل وسداد مديونية العميل", titleEn: "Collect POS Customer Debt", moduleKey: "pos", isHighRisk: false),
                    SecurityPermissionItem(key: "pos.credit.reverse", titleAr: "عكس تحصيلات وتسويات العملاء", titleEn: "Reverse Customer Collections", moduleKey: "pos", isHighRisk: true),
                    SecurityPermissionItem(key: "pos.credit.clear", titleAr: "تأكيد أو رفض تسوية سندات التحصيل", titleEn: "Clear or Reject Collection Tenders", moduleKey: "pos", isHighRisk: true),
                    SecurityPermissionItem(key: "pos.credit.writeoff", titleAr: "شطب مديونيات العملاء المتعثرة", titleEn: "Write Off POS Customer Debt", moduleKey: "pos", isHighRisk: true),
                    SecurityPermissionItem(key: "pos.credit.refund", titleAr: "تسوية أو استرداد البيع الآجل", titleEn: "Adjust or Refund Customer Credit", moduleKey: "pos", isHighRisk: true)
                ]
            ),
            SecurityPermissionModule(
                key: "branches",
                titleAr: "الفروع ومواقع العمليات",
                titleEn: "Store Branches & Hubs",
                icon: "building.2.fill",
                permissions: [
                    SecurityPermissionItem(key: "branches.view", titleAr: "عرض بيانات وسجلات الفروع", titleEn: "View Branches", moduleKey: "branches", isHighRisk: false),
                    SecurityPermissionItem(key: "branches.manage", titleAr: "تعديل وإضافة الفروع وساعات العمل", titleEn: "Manage Branch Hubs", moduleKey: "branches", isHighRisk: true)
                ]
            ),
            SecurityPermissionModule(
                key: "support",
                titleAr: "محادثات الدعم الفني والشكاوى",
                titleEn: "Support Chats & Tickets",
                icon: "headphones",
                permissions: [
                    SecurityPermissionItem(key: "support.view", titleAr: "عرض محادثات واستفسارات العملاء", titleEn: "View Support Inquiries", moduleKey: "support", isHighRisk: false),
                    SecurityPermissionItem(key: "support.manage", titleAr: "الرد وحل النزاعات وإغلاق التذاكر", titleEn: "Reply & Resolve Tickets", moduleKey: "support", isHighRisk: false)
                ]
            ),
            SecurityPermissionModule(
                key: "services",
                titleAr: "الخدمات والمواعيد والعيادات",
                titleEn: "Services, Clinics & Bookings",
                icon: "cross.case.fill",
                permissions: [
                    SecurityPermissionItem(key: "services.view", titleAr: "عرض مواعيد العيادات والخدمات", titleEn: "View Booked Appointments", moduleKey: "services", isHighRisk: false),
                    SecurityPermissionItem(key: "services.manage", titleAr: "إدارة أسعار وباقات الخدمات", titleEn: "Manage Service Packages", moduleKey: "services", isHighRisk: false)
                ]
            ),
            SecurityPermissionModule(
                key: "accounting",
                titleAr: "المحاسبة والدفاتر المالية والضرائب",
                titleEn: "Accounting, Ledgers & Tax",
                icon: "chart.line.uptrend.xyaxis",
                permissions: [
                    SecurityPermissionItem(key: "accounting.view", titleAr: "عرض القيود المحاسبية وميزان المراجعة", titleEn: "View Accounting Books", moduleKey: "accounting", isHighRisk: false),
                    SecurityPermissionItem(key: "accounting.manage", titleAr: "إقفال الفترات وإجراء القيود اليومية", titleEn: "Post Journals & Close Fiscal Periods", moduleKey: "accounting", isHighRisk: true)
                ]
            ),
            SecurityPermissionModule(
                key: "hotel",
                titleAr: "فندق الحيوانات الأليفة والإقامة",
                titleEn: "Pets Hotel & Boarding",
                icon: "bed.double.fill",
                permissions: [
                    SecurityPermissionItem(key: "hotel.view", titleAr: "عرض حجوزات وغرف الفندق", titleEn: "View Hotel Stays", moduleKey: "hotel", isHighRisk: false),
                    SecurityPermissionItem(key: "hotel.reservations.manage", titleAr: "إدارة الحجوزات وخطط الرعاية والتغذية", titleEn: "Manage Hotel Care Plans & Reservations", moduleKey: "hotel", isHighRisk: false),
                    SecurityPermissionItem(key: "hotel.checkin", titleAr: "تسجيل دخول وخروج النزلاء", titleEn: "Check-in & Check-out Guests", moduleKey: "hotel", isHighRisk: false)
                ]
            ),
            SecurityPermissionModule(
                key: "categories",
                titleAr: "شجرة التصنيفات والأنواع",
                titleEn: "Taxonomy & Categories",
                icon: "folder.fill.badge.gearshape",
                permissions: [
                    SecurityPermissionItem(key: "categories.view", titleAr: "عرض الأنواع والتصنيفات", titleEn: "View Categories", moduleKey: "categories", isHighRisk: false),
                    SecurityPermissionItem(key: "categories.manage", titleAr: "إضافة وتعديل التصنيفات وسلالات الحيوانات", titleEn: "Manage Breeds & Taxonomies", moduleKey: "categories", isHighRisk: false)
                ]
            ),
            SecurityPermissionModule(
                key: "audit",
                titleAr: "سجل التدقيق الرقابي والعمليات",
                titleEn: "Immutable Audit Trail",
                icon: "shield.lefthalf.filled",
                permissions: [
                    SecurityPermissionItem(key: "audit.view", titleAr: "مراجعة وفحص السجل الأمني والرقابي", titleEn: "Inspect Security Audit Trail", moduleKey: "audit", isHighRisk: true)
                ]
            ),
            SecurityPermissionModule(
                key: "moderation",
                titleAr: "الرقابة وفحص المحتوى والبلاغات",
                titleEn: "Content Moderation & Reports",
                icon: "exclamationmark.shield.fill",
                permissions: [
                    SecurityPermissionItem(key: "moderation.view", titleAr: "عرض بلاغات المحتوى غير الملائم", titleEn: "View Flagged Reports", moduleKey: "moderation", isHighRisk: false),
                    SecurityPermissionItem(key: "moderation.manage", titleAr: "اتخاذ إجراءات الحظر والإزالة الفورية", titleEn: "Enforce Content Takedowns", moduleKey: "moderation", isHighRisk: true)
                ]
            ),
            SecurityPermissionModule(
                key: "notifications",
                titleAr: "الإشعارات والتنبيهات المباشرة",
                titleEn: "Broadcast Notifications",
                icon: "bell.badge.fill",
                permissions: Self.canonicalPermissionItems([kStaffPermNotificationsView], moduleKey: "notifications") + [
                    SecurityPermissionItem(key: "notifications.send", titleAr: "إرسال إشعارات جماعية للعملاء", titleEn: "Broadcast Push Notifications", moduleKey: "notifications", isHighRisk: true)
                ]
            ),
            SecurityPermissionModule(
                key: "settings",
                titleAr: "إعدادات المنصة والسياسات",
                titleEn: "Platform System Settings",
                icon: "gearshape.2.fill",
                permissions: [
                    SecurityPermissionItem(key: "settings.view", titleAr: "عرض سياسات وإعدادات النظام", titleEn: "View Platform Settings", moduleKey: "settings", isHighRisk: false),
                    SecurityPermissionItem(key: "settings.manage", titleAr: "تعديل إعدادات بوابات الدفع والتوصيل", titleEn: "Configure Gateway & System Rules", moduleKey: "settings", isHighRisk: true)
                ]
            )
        ]

        self.modules = list
        var flat: [SecurityPermissionItem] = []
        for m in list {
            flat.append(contentsOf: m.permissions)
        }
        self.allPermissions = flat
        self.totalPermissionsCount = flat.count
    }
}

// MARK: - 3. Unified Platform Role Model

public struct PlatformRoleModel: Identifiable, Hashable, Sendable {
    public let id: String
    public let key: String
    public let titleAr: String
    public let titleEn: String
    public let descAr: String
    public let descEn: String
    public let rank: Int
    public let clearanceTier: SecurityClearanceTier
    public let isBuiltIn: Bool
    public let iconName: String
    public let accentHex: String?
    public let permissions: Set<String>
    public let assignedStaffUids: Set<String>
    public var revision: Int = 0
    public var isModifiedBuiltIn: Bool = false
    public var overrideDocumentId: String? = nil
    public var builtInOverrideKey: String? = nil

    public var canResetToDefault: Bool {
        isBuiltIn && isModifiedBuiltIn
    }

    public var localizedTitle: String {
        Language.isRTL() ? titleAr : titleEn
    }

    public var localizedDesc: String {
        Language.isRTL() ? descAr : descEn
    }

    public var accentColor: Color {
        if let hex = accentHex, !hex.isEmpty {
            return Color(hex: hex)
        }
        return clearanceTier.primaryColor
    }

    public var coveragePercentage: Double {
        let total = Double(SecurityPermissionCatalog.shared.totalPermissionsCount)
        guard total > 0 else { return 0 }
        return Double(permissions.count) / total
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(rank)
        hasher.combine(permissions)
        hasher.combine(assignedStaffUids)
        hasher.combine(isModifiedBuiltIn)
        hasher.combine(overrideDocumentId)
    }

    public static func == (lhs: PlatformRoleModel, rhs: PlatformRoleModel) -> Bool {
        lhs.id == rhs.id &&
        lhs.rank == rhs.rank &&
        lhs.permissions == rhs.permissions &&
        lhs.assignedStaffUids == rhs.assignedStaffUids &&
        lhs.isModifiedBuiltIn == rhs.isModifiedBuiltIn &&
        lhs.overrideDocumentId == rhs.overrideDocumentId
    }

    // MARK: - Canonical Built-in Foundation Roles (16 Roles)
    public static func builtInFoundationRoles(staffRoleMap: [String: Set<String>] = [:]) -> [PlatformRoleModel] {
        return [
            // 1. super_admin (100)
            PlatformRoleModel(
                id: PPStaffRole.superAdmin.rawValue,
                key: PPStaffRole.superAdmin.rawValue,
                titleAr: "مدير النظام السيادي",
                titleEn: "Super Administrator",
                descAr: "تحكّم كامل في جميع وحدات المنصة وإدارة الموظفين والسياسات الأمنية الحاكمة",
                descEn: "Supreme platform control, cryptographic authority, IAM and policy governance",
                rank: 100,
                clearanceTier: .tier1,
                isBuiltIn: true,
                iconName: "crown.fill",
                accentHex: "#B81430",
                permissions: Set(SecurityPermissionCatalog.shared.allPermissions.map { $0.key }),
                assignedStaffUids: staffRoleMap[PPStaffRole.superAdmin.rawValue] ?? []
            ),
            // 2. owner (95)
            PlatformRoleModel(
                id: PPStaffRole.owner.rawValue,
                key: PPStaffRole.owner.rawValue,
                titleAr: "المالك السيادي",
                titleEn: "Platform Owner",
                descAr: "صلاحيات سيادية مطلقة تشمل الهيكلة المالية وإدارة النظام وتراخيص الكيانات",
                descEn: "Absolute enterprise authority, banking settlement, entity ownership",
                rank: 95,
                clearanceTier: .tier1,
                isBuiltIn: true,
                iconName: "star.fill",
                accentHex: "#D4AF37",
                permissions: Set(SecurityPermissionCatalog.shared.allPermissions.map { $0.key }),
                assignedStaffUids: staffRoleMap[PPStaffRole.owner.rawValue] ?? []
            ),
            // 3. operations_manager (85)
            PlatformRoleModel(
                id: PPStaffRole.operationsManager.rawValue,
                key: PPStaffRole.operationsManager.rawValue,
                titleAr: "مدير العمليات التنفيذية",
                titleEn: "Operations Director",
                descAr: "إشراف شامل على تدفق الطلبات، مراقبة المخزون، التوصيل، والتدخل السيادي",
                descEn: "Executive director of fulfillment, branch workflows, dispatch and inventory",
                rank: 85,
                clearanceTier: .tier2,
                isBuiltIn: true,
                iconName: "gearshape.2.fill",
                accentHex: "#1472B8",
                permissions: Set([
                    "dashboard.view", "staff.view", "users.view", "users.manage", "stock.view", "stock.manage", "stock.create",
                    "listings.view", "listings.manage", "listings.moderate", "payments.view", "delivery.view", "delivery.dispatch",
                    "delivery.override", "delivery.cod.reconcile", "pos.view", "pos.sell", "pos.history",
                    "pos.credit.read", "pos.credit_terms.manage", "pos.credit.issue",
                    "pos.credit.approve", "pos.credit.collect", "branches.view",
                    "support.view", "support.manage", "services.view", "services.manage", "hotel.view", "hotel.reservations.manage",
                    "categories.view", "categories.manage", "moderation.view", "moderation.manage", "notifications.view", "notifications.send"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.operationsManager.rawValue] ?? []
            ),
            // 4. security_admin (82)
            PlatformRoleModel(
                id: PPStaffRole.securityAdmin.rawValue,
                key: PPStaffRole.securityAdmin.rawValue,
                titleAr: "مسؤول الأمان وحوكمة الصلاحيات",
                titleEn: "Security & IAM Director",
                descAr: "إدارة الأمن والهوية والاعتمادات وحماية الصلاحيات وتدقيق الوصول المشبوه",
                descEn: "Security, IAM policies, access control governance, and threat mitigation",
                rank: 82,
                clearanceTier: .tier2,
                isBuiltIn: true,
                iconName: "lock.shield.fill",
                accentHex: "#0284C7",
                permissions: Set([
                    "dashboard.view", "staff.view", "audit.view", "users.view", "users.restrictions.view", "settings.view",
                    "notifications.view", "notifications.inbox.view", "iam.staff.read", "iam.staff.create", "iam.staff.update",
                    "iam.staff.disable", "iam.role.read", "iam.role.create", "iam.role.update", "iam.role.delete",
                    "iam.binding.read", "iam.binding.grant", "iam.binding.revoke", "iam.elevation.request",
                    "iam.elevation.approve", "iam.elevation.revoke", "iam.projection.reconcile", "iam.policy.read"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.securityAdmin.rawValue] ?? []
            ),
            // 5. branch_manager (78)
            PlatformRoleModel(
                id: PPStaffRole.branchManager.rawValue,
                key: PPStaffRole.branchManager.rawValue,
                titleAr: "مدير الفرع الميداني",
                titleEn: "Branch General Manager",
                descAr: "حوكمة وإدارة الفرع ومخزون المستودع وصندوق المبيعات وفريق الصالة",
                descEn: "Full management of local branch hub, stock transfers, registers and local staff",
                rank: 78,
                clearanceTier: .tier2,
                isBuiltIn: true,
                iconName: "building.2.fill",
                accentHex: "#2563EB",
                permissions: Set([
                    "dashboard.view", "staff.view", "users.view", "stock.view", "stock.manage", "payments.view",
                    "pos.view", "pos.sell", "pos.history", "pos.credit.read", "pos.credit_terms.manage",
                    "pos.credit.issue", "pos.credit.collect", "branches.view", "hotel.view", "hotel.reservations.manage",
                    "hotel.checkin", "services.view", "support.view"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.branchManager.rawValue] ?? []
            ),
            // 6. inventory_manager (72)
            PlatformRoleModel(
                id: PPStaffRole.inventoryManager.rawValue,
                key: PPStaffRole.inventoryManager.rawValue,
                titleAr: "مدير سلاسل الإمداد والمخزون",
                titleEn: "Inventory & Supply Director",
                descAr: "إدارة كتالوج المنتجات والمستلزمات، توليد الباركود، التسعير، والتوريدات",
                descEn: "Catalog management, wholesale pricing, barcode generation, inventory transfers",
                rank: 72,
                clearanceTier: .tier2,
                isBuiltIn: true,
                iconName: "cube.box.fill",
                accentHex: "#EA580C",
                permissions: Set([
                    "dashboard.view", "stock.view", "stock.manage", "stock.create", "stock.delete",
                    "categories.view", "categories.manage", "branches.view"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.inventoryManager.rawValue] ?? []
            ),
            // 7. payments_manager (70)
            PlatformRoleModel(
                id: PPStaffRole.paymentsManager.rawValue,
                key: PPStaffRole.paymentsManager.rawValue,
                titleAr: "مدير الخزينة والمدفوعات",
                titleEn: "Treasury & Payments Director",
                descAr: "إدارة نقاط البيع، تسوية الحسابات، تفويض استرداد المبالغ، والتدقيق المالي",
                descEn: "Payment gateways, POS settlements, transaction disputes, refund authorization",
                rank: 70,
                clearanceTier: .tier2,
                isBuiltIn: true,
                iconName: "creditcard.fill",
                accentHex: "#0D9488",
                permissions: Set([
                    "dashboard.view", "payments.view", "payments.manage", "payments.refund",
                    "accounting.view", "pos.view", "pos.history", "delivery.cod.reconcile"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.paymentsManager.rawValue] ?? []
            ),
            // 8. accountant (65)
            PlatformRoleModel(
                id: PPStaffRole.accountant.rawValue,
                key: PPStaffRole.accountant.rawValue,
                titleAr: "المحاسب المالي القانوني",
                titleEn: "Certified Accountant",
                descAr: "مراجعة الدفاتر، القيود اليومية، ميزان المراجعة، والإقرارات الضريبية",
                descEn: "Ledger posting, journal auditing, tax filing, balance reconciliation",
                rank: 65,
                clearanceTier: .tier2,
                isBuiltIn: true,
                iconName: "chart.line.uptrend.xyaxis",
                accentHex: "#4F46E5",
                permissions: Set([
                    "dashboard.view", "accounting.view", "accounting.manage", "payments.view",
                    "reports.view", "reports.export"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.accountant.rawValue] ?? []
            ),
            // 9. compliance_auditor (60)
            PlatformRoleModel(
                id: PPStaffRole.complianceAuditor.rawValue,
                key: PPStaffRole.complianceAuditor.rawValue,
                titleAr: "مدقق الامتثال والرقابة القانونية",
                titleEn: "Compliance & Audit Officer",
                descAr: "تدقيق ومراجعة الامتثال عبر العمليات والدفاتر المالية وسجلات النظام الرقابية",
                descEn: "Read-only compliance audit across operational workflows and ledgers",
                rank: 60,
                clearanceTier: .tier2,
                isBuiltIn: true,
                iconName: "doc.text.magnifyingglass",
                accentHex: "#6366F1",
                permissions: Set([
                    "dashboard.view", "audit.view", "payments.view", "accounting.view", "reports.view", "reports.export", "staff.view"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.complianceAuditor.rawValue] ?? []
            ),
            // 10. support_agent (45)
            PlatformRoleModel(
                id: PPStaffRole.supportAgent.rawValue,
                key: PPStaffRole.supportAgent.rawValue,
                titleAr: "أخصائي الدعم وخدمة العملاء",
                titleEn: "Customer Care Specialist",
                descAr: "الرد على محادثات العملاء، متابعة الشكاوى، وتقديم حلول الخدمة المباشرة",
                descEn: "Live customer chat handling, dispute mediation, ticket escalations",
                rank: 45,
                clearanceTier: .tier3,
                isBuiltIn: true,
                iconName: "headphones",
                accentHex: "#7C3AED",
                permissions: Set([
                    "support.view", "support.manage", "users.view", "listings.view", "hotel.view", "services.view"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.supportAgent.rawValue] ?? []
            ),
            // 11. content_publisher (40)
            PlatformRoleModel(
                id: PPStaffRole.contentPublisher.rawValue,
                key: PPStaffRole.contentPublisher.rawValue,
                titleAr: "ناشر المحتوى والإعلانات المعتمدة",
                titleEn: "Content & Ad Publisher",
                descAr: "اعتماد ونشر إعلانات الحيوانات والخدمات وإرسال الإشعارات الترويجية",
                descEn: "Publishing and moderating animal ads, broadcasts, and featured promotions",
                rank: 40,
                clearanceTier: .tier3,
                isBuiltIn: true,
                iconName: "megaphone.fill",
                accentHex: "#EC4899",
                permissions: Set([
                    "listings.view", "listings.manage", "listings.moderate", "notifications.view", "notifications.send"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.contentPublisher.rawValue] ?? []
            ),
            // 12. content_editor (38)
            PlatformRoleModel(
                id: PPStaffRole.contentEditor.rawValue,
                key: PPStaffRole.contentEditor.rawValue,
                titleAr: "محرر ومراجع المحتوى والوسائط",
                titleEn: "Media & Content Editor",
                descAr: "تعديل وتنسيق أوصاف المنتجات وتصنيف الفئات ومراجعة وسائط العرض",
                descEn: "Product catalog descriptions, media updates, category classifications",
                rank: 38,
                clearanceTier: .tier3,
                isBuiltIn: true,
                iconName: "pencil.and.outline",
                accentHex: "#F43F5E",
                permissions: Set([
                    "listings.view", "listings.manage", "categories.view", "support.view"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.contentEditor.rawValue] ?? []
            ),
            // 13. warehouse (35)
            PlatformRoleModel(
                id: PPStaffRole.warehouse.rawValue,
                key: PPStaffRole.warehouse.rawValue,
                titleAr: "أخصائي مناولة المستودع والتجهيز",
                titleEn: "Warehouse Fulfillment Officer",
                descAr: "تجهيز الشحنات، الفرز والتعبئة، مسح الباركود، وتسليم مناديب التوصيل",
                descEn: "Order pick-pack, barcode scan verification, courier dispatch handover",
                rank: 35,
                clearanceTier: .tier3,
                isBuiltIn: true,
                iconName: "shippingbox.fill",
                accentHex: "#059669",
                permissions: Set([
                    "stock.view", "stock.manage", "delivery.view", "delivery.dispatch"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.warehouse.rawValue] ?? []
            ),
            // 14. sales (30)
            PlatformRoleModel(
                id: PPStaffRole.sales.rawValue,
                key: PPStaffRole.sales.rawValue,
                titleAr: "أمين صندوق ومبيعات الصالة",
                titleEn: "POS Cashier & Retail Floor",
                descAr: "إتمام عمليات البيع السريع وإصدار الفواتير وتسجيل بيانات الحيوانات المباعة",
                descEn: "POS cashier checkout, receipt printing, customer order intake",
                rank: 30,
                clearanceTier: .tier3,
                isBuiltIn: true,
                iconName: "cart.fill",
                accentHex: "#10B981",
                permissions: Set([
                    "pos.view", "pos.sell", "pos.history", "pos.credit.read", "pos.credit.issue", "stock.view", "users.view"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.sales.rawValue] ?? []
            ),
            // 15. delivery_driver (25)
            PlatformRoleModel(
                id: PPStaffRole.deliveryDriver.rawValue,
                key: PPStaffRole.deliveryDriver.rawValue,
                titleAr: "سائق توصيل معتمد",
                titleEn: "Fleet Delivery Driver",
                descAr: "سائق الأسطول الميداني الرسمي: إدارة مهام التوصيل الخاصة به واستلام الشحنات وتحديث حالات التسليم",
                descEn: "Official fleet delivery courier: active delivery run sheet, shipment drop-off and availability",
                rank: 25,
                clearanceTier: .tier3,
                isBuiltIn: true,
                iconName: "location.north.line.fill",
                accentHex: "#0284C7",
                permissions: Set([
                    "delivery.tasks.manage", "notifications.view"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.deliveryDriver.rawValue] ?? []
            ),
            // 16. viewer (10)
            PlatformRoleModel(
                id: PPStaffRole.viewer.rawValue,
                key: PPStaffRole.viewer.rawValue,
                titleAr: "مراقب قياسات الأداء والتقارير",
                titleEn: "Telemetry & Performance Observer",
                descAr: "اطلاع ورصد فقط على المؤشرات التشغيلية والتقارير دون إمكانية التعديل",
                descEn: "Restricted read-only operational telemetry and business dashboard observer",
                rank: 10,
                clearanceTier: .tier4,
                isBuiltIn: true,
                iconName: "eye.fill",
                accentHex: "#64748B",
                permissions: Set([
                    "dashboard.view", "reports.view"
                ]),
                assignedStaffUids: staffRoleMap[PPStaffRole.viewer.rawValue] ?? []
            )
        ]
    }

    public static let builtInRoles: [PlatformRoleModel] = builtInFoundationRoles()

    public static func role(for key: String, customRoles: [PlatformRoleModel] = []) -> PlatformRoleModel? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return builtInRoles.last }
        if let custom = customRoles.first(where: { $0.id == trimmed || $0.key == trimmed }) {
            return custom
        }
        if let builtIn = builtInRoles.first(where: { $0.id == trimmed || $0.key == trimmed }) {
            return builtIn
        }
        if trimmed.hasPrefix("custom_") {
            let stripped = String(trimmed.dropFirst(7))
            if let custom = customRoles.first(where: { $0.id == stripped || $0.key == stripped }) {
                return custom
            }
        }
        return nil
    }
}

// MARK: - 4. ViewModel (Reactive Firestore IAM Stream & Mutations)

@MainActor
public final class AdminRoleRankViewModel: ObservableObject {
    @Published public private(set) var allRoles: [PlatformRoleModel] = []
    @Published public private(set) var filteredRoles: [PlatformRoleModel] = []
    @Published public private(set) var staffMembers: [PPStaffDoc] = []
    @Published public var selectedTierFilter: String = "all"
    @Published public var searchText: String = ""
    @Published public private(set) var isLoading: Bool = false
    @Published public var errorMessage: String? = nil
    @Published public private(set) var canManage: Bool = false
    @Published public private(set) var canCreateRole: Bool = false
    @Published public private(set) var canUpdateRole: Bool = false
    @Published public private(set) var canDeleteRole: Bool = false

    // Sheets & Dialogs State
    @Published public var inspectingMatrixRole: PlatformRoleModel? = nil
    @Published public var inspectingStaffRole: PlatformRoleModel? = nil
    @Published public var editingRole: PlatformRoleModel? = nil
    @Published public var cloningRole: PlatformRoleModel? = nil
    @Published public var isShowingEditor: Bool = false
    @Published public var roleToDelete: PlatformRoleModel? = nil
    @Published public var deletionErrorMessage: String? = nil
    @Published public var toastMessage: String? = nil

    private nonisolated(unsafe) var staffListener: (any ListenerRegistration)?
    private nonisolated(unsafe) var customRolesListener: (any ListenerRegistration)?

    public init() {
        evaluatePermissions()
        recomputeRoles()
    }

    deinit {
        staffListener?.remove()
        customRolesListener?.remove()
    }

    public func evaluatePermissions() {
        let staff = PPStaffAuth.shared().cachedCurrentStaff
        let isRootOrAdmin = staff?.isAdmin() == true || staff?.role == PPStaffRole.superAdmin || staff?.role == PPStaffRole.owner
        self.canCreateRole = isRootOrAdmin || (staff?.hasPermission(kStaffPermIamRoleCreate) ?? false)
        self.canUpdateRole = isRootOrAdmin || (staff?.hasPermission(kStaffPermIamRoleUpdate) ?? false)
        self.canDeleteRole = isRootOrAdmin || (staff?.hasPermission(kStaffPermIamRoleDelete) ?? false)
        self.canManage = canCreateRole || canUpdateRole || canDeleteRole
    }

    public func startListening() {
        evaluatePermissions()
        if allRoles.isEmpty {
            isLoading = true
        }
        errorMessage = nil

        // Listen to Staff Roster for live role assignment counts
        staffListener?.remove()
        staffListener = PPStaffAuth.shared().listenAllStaff { [weak self] docs, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let docs {
                    self.staffMembers = docs
                    self.recomputeRoles()
                }
            }
        }

        // Listen to Firestore `staff_roles` collection
        customRolesListener?.remove()
        let db = Firestore.firestore()
        customRolesListener = db.collection("staff_roles").addSnapshotListener { [weak self] snapshot, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isLoading = false
                if let error {
                    self.errorMessage = error.localizedDescription
                    return
                }
                self.parseCustomRoles(snapshot?.documents ?? [])
            }
        }
    }

    public func stopListening() {
        staffListener?.remove()
        customRolesListener?.remove()
    }

    private var rawCustomRoleDocs: [QueryDocumentSnapshot] = []

    private func parseCustomRoles(_ docs: [QueryDocumentSnapshot]) {
        self.rawCustomRoleDocs = docs
        recomputeRoles()
    }

    private func recomputeRoles() {
        // Map assigned staff by role identifier
        var staffRoleMap: [String: Set<String>] = [:]
        for member in staffMembers {
            let roleId = (member.roleIdentifier.isEmpty ? member.role.rawValue : member.roleIdentifier).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !roleId.isEmpty else { continue }
            staffRoleMap[roleId, default: []].insert(member.uid)
            if roleId.hasPrefix("custom_") {
                let stripped = String(roleId.dropFirst(7))
                staffRoleMap[stripped, default: []].insert(member.uid)
            }
        }

        // 1. Built-in Canonical System Foundation Roles
        let foundationRoles = PlatformRoleModel.builtInFoundationRoles(staffRoleMap: staffRoleMap)
        var foundationMap: [String: PlatformRoleModel] = [:]
        for r in foundationRoles {
            foundationMap[r.key] = r
            foundationMap[r.id] = r
        }

        var customRoles: [PlatformRoleModel] = []
        var overrideRoles: [String: PlatformRoleModel] = [:]

        // 2. Custom Roles and Overrides Parsed from Firestore
        for doc in rawCustomRoleDocs {
            let data = doc.data()
            if (data["status"] as? String) == "retired" { continue }
            let nameMap = data["name"] as? [String: String] ?? [:]
            let descMap = data["description"] as? [String: String] ?? [:]
            let perms = data["permissions"] as? [String] ?? []
            let rankNum = (data["rank"] as? NSNumber)?.intValue ?? 50
            let icon = data["iconName"] as? String ?? "shield.lefthalf.filled"
            let accent = data["accentHex"] as? String ?? "#E11D48"
            let tierRaw = data["securityLevel"] as? String ?? ""
            let tier = SecurityClearanceTier(rawValue: tierRaw) ?? SecurityClearanceTier.tierForRank(rankNum)
            let builtInOverrideKey = data["builtInOverrideKey"] as? String

            let titleAr = nameMap["ar"]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? nameMap["ar"]!
                : (nameMap["en"] ?? doc.documentID)
            let titleEn = nameMap["en"]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? nameMap["en"]!
                : titleAr

            let descAr = descMap["ar"] ?? ""
            let descEn = descMap["en"] ?? descAr

            let staffUids = staffRoleMap[doc.documentID] ?? staffRoleMap["custom_\(doc.documentID)"] ?? []
            let roleKey = doc.documentID.hasPrefix("custom_") ? doc.documentID : "custom_\(doc.documentID)"
            let revision = (data["revision"] as? NSNumber)?.intValue ?? 0

            // Check if this document represents an override for a built-in role
            var targetBuiltInKey: String? = builtInOverrideKey
            if targetBuiltInKey == nil && doc.documentID.hasPrefix("custom_override_") {
                let suffix = String(doc.documentID.dropFirst(16))
                if let baseRole = foundationRoles.first(where: { suffix == $0.key || suffix.hasPrefix("\($0.key)_") }) {
                    targetBuiltInKey = baseRole.key
                } else {
                    targetBuiltInKey = suffix
                }
            }

            if let targetBuiltInKey, let foundation = foundationMap[targetBuiltInKey] {
                var combinedStaff = foundation.assignedStaffUids
                combinedStaff.formUnion(staffUids)
                if let mappedUids = staffRoleMap[foundation.key] { combinedStaff.formUnion(mappedUids) }
                if let mappedUids = staffRoleMap[foundation.id] { combinedStaff.formUnion(mappedUids) }

                let overridden = PlatformRoleModel(
                    id: foundation.id,
                    key: foundation.key,
                    titleAr: titleAr,
                    titleEn: titleEn,
                    descAr: descAr,
                    descEn: descEn,
                    rank: rankNum,
                    clearanceTier: tier,
                    isBuiltIn: true,
                    iconName: icon,
                    accentHex: accent,
                    permissions: Set(perms),
                    assignedStaffUids: combinedStaff,
                    revision: revision,
                    isModifiedBuiltIn: true,
                    overrideDocumentId: doc.documentID,
                    builtInOverrideKey: targetBuiltInKey
                )
                overrideRoles[targetBuiltInKey] = overridden
            } else {
                customRoles.append(
                    PlatformRoleModel(
                        id: doc.documentID,
                        key: roleKey,
                        titleAr: titleAr,
                        titleEn: titleEn,
                        descAr: descAr,
                        descEn: descEn,
                        rank: rankNum,
                        clearanceTier: tier,
                        isBuiltIn: false,
                        iconName: icon,
                        accentHex: accent,
                        permissions: Set(perms),
                        assignedStaffUids: staffUids,
                        revision: revision,
                        isModifiedBuiltIn: false,
                        overrideDocumentId: nil,
                        builtInOverrideKey: nil
                    )
                )
            }
        }

        // 3. Assemble merged role hierarchy
        var merged: [PlatformRoleModel] = []
        for foundation in foundationRoles {
            if let overridden = overrideRoles[foundation.key] ?? overrideRoles[foundation.id] {
                merged.append(overridden)
            } else {
                merged.append(foundation)
            }
        }
        merged.append(contentsOf: customRoles)
        merged.sort { $0.rank > $1.rank }
        self.allRoles = merged
        applyFilter()
    }

    public func applyFilter() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        self.filteredRoles = allRoles.filter { role in
            if selectedTierFilter == "custom_only" {
                if role.isBuiltIn { return false }
            } else if selectedTierFilter != "all" {
                if role.clearanceTier.rawValue != selectedTierFilter { return false }
            }

            if query.isEmpty { return true }

            let matchesTitle = role.titleAr.lowercased().contains(query) || role.titleEn.lowercased().contains(query)
            let matchesDesc = role.descAr.lowercased().contains(query) || role.descEn.lowercased().contains(query)
            let matchesRank = "\(role.rank)".contains(query)
            let matchesPermission = role.permissions.contains { $0.lowercased().contains(query) }

            return matchesTitle || matchesDesc || matchesRank || matchesPermission
        }
    }

    // MARK: - Mutations with Audit Logging

    public func saveRole(
        role: PlatformRoleModel?,
        titleAr: String,
        titleEn: String,
        descAr: String,
        descEn: String,
        rank: Int,
        tier: SecurityClearanceTier,
        iconName: String,
        accentHex: String,
        permissions: Set<String>,
        idempotencyKey: String? = nil,
        completion: @escaping (Bool, String?) -> Void
    ) {
        let isEditing = role != nil
        let authorized = isEditing ? canUpdateRole : canCreateRole
        guard authorized else {
            let msg = Language.get("RoleRank_Unauthorized", alter: "ليس لديك الصلاحية الكافية لتعديل أو إنشاء الأدوار")
            self.errorMessage = msg
            completion(false, msg)
            return
        }

        let cleanAr = titleAr.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanEn = titleEn.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAr.isEmpty || !cleanEn.isEmpty else {
            let msg = Language.get("RoleRank_EmptyName", alter: "يرجى إدخال اسم الدور")
            self.errorMessage = msg
            completion(false, msg)
            return
        }
        let finalAr = cleanAr.isEmpty ? cleanEn : cleanAr
        let finalEn = cleanEn.isEmpty ? cleanAr : cleanEn

        let cleanDescAr = descAr.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDescEn = descEn.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalDescAr = cleanDescAr.isEmpty ? cleanDescEn : cleanDescAr
        let finalDescEn = cleanDescEn.isEmpty ? cleanDescAr : cleanDescEn

        var canonicalPermissions = Set<String>()
        for p in permissions {
            var key = p.trimmingCharacters(in: .whitespacesAndNewlines)
            if key == "pos.credit_terms.issue" { key = "pos.credit.issue" }
            if key == "pos.credit_terms.approve" { key = "pos.credit.approve" }
            if key == "hotel.manage" { key = "hotel.reservations.manage" }
            if !key.isEmpty {
                canonicalPermissions.insert(key)
            }
        }

        guard !canonicalPermissions.isEmpty else {
            let msg = Language.get("RoleRank_EmptyPermissions", alter: "يجب اختيار صلاحية واحدة على الأقل للدور")
            self.errorMessage = msg
            completion(false, msg)
            return
        }

        var payload: [String: Any] = [
            "name": [
                "ar": finalAr,
                "en": finalEn
            ],
            "description": [
                "ar": finalDescAr,
                "en": finalDescEn
            ],
            "rank": rank,
            "securityLevel": tier.rawValue,
            "iconName": iconName,
            "accentHex": accentHex,
            "permissions": Array(canonicalPermissions)
        ]

        let opKey = (idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? idempotencyKey!
            : UUID().uuidString

        let functions = Functions.functions(region: "us-central1")

        if let existingRole = role {
            if existingRole.isBuiltIn {
                // Built-in Role Override
                payload["builtInOverrideKey"] = existingRole.key
                if let overrideDocId = existingRole.overrideDocumentId, !overrideDocId.isEmpty {
                    var command = payload
                    command["roleId"] = overrideDocId
                    command["expectedRevision"] = max(0, existingRole.revision)
                    command["idempotencyKey"] = opKey
                    command["reason"] = "admin_role_rank_builtin_override_update"
                    functions.httpsCallable("updateStaffRole").call(command) { [weak self] _, error in
                        guard let self = self else { return }
                        if let error {
                            let desc = error.localizedDescription
                            self.errorMessage = desc
                            completion(false, desc)
                            return
                        }
                        self.toastMessage = Language.get("RoleRank_Save_Success", alter: "تم حفظ وتطبيق الدور بنجاح")
                        completion(true, nil)
                    }
                } else {
                    let freshOverrideId = "custom_override_\(existingRole.key)_\(UUID().uuidString.prefix(6).lowercased())"
                    var command = payload
                    command["roleId"] = freshOverrideId
                    command["expectedRevision"] = 0
                    command["idempotencyKey"] = opKey
                    command["reason"] = "admin_role_rank_builtin_override_create"
                    functions.httpsCallable("createStaffRole").call(command) { [weak self] _, error in
                        guard let self = self else { return }
                        if let error {
                            let desc = error.localizedDescription
                            self.errorMessage = desc
                            completion(false, desc)
                            return
                        }
                        self.toastMessage = Language.get("RoleRank_Save_Success", alter: "تم حفظ وتطبيق الدور بنجاح")
                        completion(true, nil)
                    }
                }
            } else {
                // Custom Role Update
                var command = payload
                command["roleId"] = existingRole.id
                command["expectedRevision"] = max(0, existingRole.revision)
                command["idempotencyKey"] = opKey
                command["reason"] = "admin_role_rank_custom_role_update"
                functions.httpsCallable("updateStaffRole").call(command) { [weak self] _, error in
                    guard let self = self else { return }
                    if let error {
                        let desc = error.localizedDescription
                        self.errorMessage = desc
                        completion(false, desc)
                        return
                    }
                    self.toastMessage = Language.get("RoleRank_Save_Success", alter: "تم حفظ وتطبيق الدور بنجاح")
                    completion(true, nil)
                }
            }
        } else {
            // New Custom Role Create
            var command = payload
            command["expectedRevision"] = 0
            command["idempotencyKey"] = opKey
            command["reason"] = "admin_role_rank_custom_role_create"
            functions.httpsCallable("createStaffRole").call(command) { [weak self] _, error in
                guard let self = self else { return }
                if let error {
                    let desc = error.localizedDescription
                    self.errorMessage = desc
                    completion(false, desc)
                    return
                }
                self.toastMessage = Language.get("RoleRank_Save_Success", alter: "تم حفظ وتطبيق الدور بنجاح")
                completion(true, nil)
            }
        }
    }

    public func saveCustomRole(
        existingId: String?,
        expectedRevision: Int,
        titleAr: String,
        titleEn: String,
        descAr: String,
        descEn: String,
        rank: Int,
        tier: SecurityClearanceTier,
        iconName: String,
        accentHex: String,
        permissions: Set<String>,
        idempotencyKey: String? = nil,
        completion: @escaping (Bool, String?) -> Void
    ) {
        let existingRole = existingId != nil ? allRoles.first(where: { $0.id == existingId }) : nil
        saveRole(
            role: existingRole,
            titleAr: titleAr,
            titleEn: titleEn,
            descAr: descAr,
            descEn: descEn,
            rank: rank,
            tier: tier,
            iconName: iconName,
            accentHex: accentHex,
            permissions: permissions,
            idempotencyKey: idempotencyKey,
            completion: completion
        )
    }

    public func resetRoleToDefault(role: PlatformRoleModel, completion: @escaping (Bool) -> Void) {
        guard canUpdateRole || canDeleteRole else {
            completion(false)
            return
        }
        guard role.isBuiltIn, let overrideDocId = role.overrideDocumentId else {
            completion(false)
            return
        }

        let command: [String: Any] = [
            "roleId": overrideDocId,
            "expectedRevision": max(0, role.revision),
            "idempotencyKey": UUID().uuidString,
            "reason": "admin_role_rank_reset_builtin_role_to_default"
        ]
        Functions.functions(region: "us-central1").httpsCallable("deleteStaffRole").call(command) { [weak self] _, error in
            guard let self = self else { return }
            if let error {
                self.errorMessage = error.localizedDescription
                completion(false)
                return
            }
            self.toastMessage = Language.get("RoleRank_Reset_Success", alter: "تمت استعادة الإعدادات الافتراضية بنجاح")
            completion(true)
        }
    }

    public func deleteCustomRole(role: PlatformRoleModel, completion: @escaping (Bool) -> Void) {
        guard canDeleteRole else {
            completion(false)
            return
        }
        guard !role.isBuiltIn else {
            completion(false)
            return
        }

        if !role.assignedStaffUids.isEmpty {
            let msg = String.localizedStringWithFormat(
                Language.get("RoleRank_Delete_Blocked_HasStaff", alter: "لا يمكن حذف هذا الدور لوجود %d موظف مسند إليه حالياً. يرجى نقل الموظفين أولاً."),
                role.assignedStaffUids.count
            )
            self.deletionErrorMessage = msg
            completion(false)
            return
        }

        let command: [String: Any] = [
            "roleId": role.id,
            "expectedRevision": max(0, role.revision),
            "idempotencyKey": UUID().uuidString,
            "reason": "admin_role_rank_custom_role_retire"
        ]
        Functions.functions(region: "us-central1").httpsCallable("deleteStaffRole").call(command) { [weak self] _, error in
            guard let self = self else { return }
            if let error {
                self.errorMessage = error.localizedDescription
                completion(false)
                return
            }
            self.toastMessage = Language.get("RoleRank_Delete_Success", alter: "تم حذف الدور بنجاح")
            completion(true)
        }
    }

}

// MARK: - 5. Color Hex Helper

fileprivate extension Color {
    init(hex: String) {
        let scanner = Scanner(string: hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted))
        var hexNumber: UInt64 = 0
        if scanner.scanHexInt64(&hexNumber) {
            let r = Double((hexNumber & 0xff0000) >> 16) / 255
            let g = Double((hexNumber & 0x00ff00) >> 8) / 255
            let b = Double(hexNumber & 0x0000ff) / 255
            self.init(red: r, green: g, blue: b)
            return
        }
        self.init(red: 0.85, green: 0.15, blue: 0.30)
    }
}

// MARK: - 6. Main Sovereign Role Rank Screen

public struct AdminRoleRankSecurityLevelsView: View {
    public var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var viewModel = AdminRoleRankViewModel()

    public init(onDismiss: (() -> Void)? = nil) {
        self.onDismiss = onDismiss
    }

    public var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                sovereignTopBar

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: AdminSpacing.md) {
                        filterAndSearchMatrix
                        rankedRolesStream
                    }
                    .frame(maxWidth: 1000)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, AdminSpacing.screenMargin)
                    .padding(.top, AdminSpacing.sm)
                    .padding(.bottom, AdminSpacing.xxl)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .refreshable {
                    viewModel.startListening()
                }
            }

            // Toast Floating Capsule
            if let toast = viewModel.toastMessage {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(.white)
                        Text(toast)
                            .font(Font.custom("Beiruti-Bold", size: 14))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color(uiColor: .ppSuccess), in: Capsule())
                    .shadow(color: Color.black.opacity(0.12), radius: 10, y: 4)
                    .padding(.bottom, AdminSpacing.lg)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        withAnimation { viewModel.toastMessage = nil }
                    }
                }
            }
        }
        .background(
            NavigationLink(
                destination: RoleRankEditorSheet(
                    existingRole: viewModel.editingRole,
                    onSave: { roleData, onComplete in
                        viewModel.saveRole(
                            role: viewModel.editingRole,
                            titleAr: roleData.titleAr,
                            titleEn: roleData.titleEn,
                            descAr: roleData.descAr,
                            descEn: roleData.descEn,
                            rank: roleData.rank,
                            tier: roleData.tier,
                            iconName: roleData.iconName,
                            accentHex: roleData.accentHex,
                            permissions: roleData.permissions,
                            idempotencyKey: roleData.idempotencyKey
                        ) { success, error in
                            onComplete(success, error)
                            if success {
                                viewModel.isShowingEditor = false
                                viewModel.editingRole = nil
                            }
                        }
                    },
                    onDismiss: {
                        viewModel.isShowingEditor = false
                        viewModel.editingRole = nil
                    }
                ),
                isActive: $viewModel.isShowingEditor
            ) {
                EmptyView()
            }
            .hidden()
        )
        .sheet(item: $viewModel.cloningRole) { role in
            RoleCloneSheet(
                sourceRole: role,
                onSave: { roleData, onComplete in
                    viewModel.saveRole(
                        role: nil,
                        titleAr: roleData.titleAr,
                        titleEn: roleData.titleEn,
                        descAr: roleData.descAr,
                        descEn: roleData.descEn,
                        rank: roleData.rank,
                        tier: roleData.tier,
                        iconName: roleData.iconName,
                        accentHex: roleData.accentHex,
                        permissions: roleData.permissions,
                        idempotencyKey: roleData.idempotencyKey
                    ) { success, error in
                        onComplete(success, error)
                        if success {
                            viewModel.cloningRole = nil
                        }
                    }
                },
                onDismiss: {
                    viewModel.cloningRole = nil
                }
            )
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .sheet(item: $viewModel.inspectingMatrixRole) { role in
            RolePermissionsMatrixSheet(role: role)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .sheet(item: $viewModel.inspectingStaffRole) { role in
            RoleAssignedStaffSheet(role: role, staffMembers: viewModel.staffMembers)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .alert(
            Language.get("Error", alter: "خطأ في العملية"),
            isPresented: Binding(
                get: { viewModel.deletionErrorMessage != nil },
                set: { if !$0 { viewModel.deletionErrorMessage = nil } }
            )
        ) {
            Button(Language.get("OK", alter: "حسناً"), role: .cancel) {
                viewModel.deletionErrorMessage = nil
            }
        } message: {
            if let err = viewModel.deletionErrorMessage {
                Text(err)
            }
        }
        .alert(
            Language.get("Error", alter: "خطأ في العملية"),
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button(Language.get("OK", alter: "حسناً"), role: .cancel) {
                viewModel.errorMessage = nil
            }
        } message: {
            if let err = viewModel.errorMessage {
                Text(err)
            }
        }
        .onAppear {
            viewModel.startListening()
        }
        .onDisappear {
            viewModel.stopListening()
        }
        .onChange(of: viewModel.searchText) { _ in
            viewModel.applyFilter()
        }
        .onChange(of: viewModel.selectedTierFilter) { _ in
            viewModel.applyFilter()
        }
        .navigationBarHidden(true)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    // MARK: - Sovereign Top Bar

    private var sovereignTopBar: some View {
        AdminSovereignNavigationBar(
            title: Language.get("RoleRank_Title", alter: "رتب الأدوار ومستويات الأمان"),
            subtitle: Language.get("RoleRank_Subtitle", alter: "الهيكل الهرمي لحوكمة الصلاحيات والوصول"),
            customTopSpacing: 0,
            onBack: {
                if let onDismiss {
                    onDismiss()
                } else {
                    dismiss()
                }
            }
        ) {
            if viewModel.canCreateRole {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    viewModel.editingRole = nil
                    viewModel.isShowingEditor = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .bold))
                        Text(Language.get("RoleRank_NewRole_Btn", alter: "إضافة دور"))
                            .font(AdminType.footnoteBold)
                            .lineLimit(1)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(
                        AdminSurface.primary,
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Language.get("RoleRank_NewRole_Btn", alter: "إضافة دور"))
            }
        }
    }

    // MARK: - Filter and Search Matrix

    private var filterAndSearchMatrix: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(viewModel.searchText.isEmpty ? AdminSurface.secondaryText : AdminSurface.primary)

                TextField(
                    Language.get("RoleRank_Search_Placeholder", alter: "ابحث باسم الدور، الرتبة، أو الصلاحيات..."),
                    text: $viewModel.searchText
                )
                .font(AdminType.callout)
                .foregroundColor(AdminSurface.primaryText)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)

                if !viewModel.searchText.isEmpty {
                    Button {
                        viewModel.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(AdminSurface.secondaryText)
                            .frame(width: 36, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Language.get("Clear", alter: "مسح"))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(
                AdminSurface.control,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(AdminSurface.hairline, lineWidth: 0.75)
            )

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    tierFilterChip(id: "all", title: Language.get("RoleRank_AllTiers", alter: "جميع المستويات"))
                    tierFilterChip(id: "tier_1", title: SecurityClearanceTier.tier1.title, color: SecurityClearanceTier.tier1.primaryColor)
                    tierFilterChip(id: "tier_2", title: SecurityClearanceTier.tier2.title, color: SecurityClearanceTier.tier2.primaryColor)
                    tierFilterChip(id: "tier_3", title: SecurityClearanceTier.tier3.title, color: SecurityClearanceTier.tier3.primaryColor)
                    tierFilterChip(id: "tier_4", title: SecurityClearanceTier.tier4.title, color: SecurityClearanceTier.tier4.primaryColor)
                    tierFilterChip(id: "custom_only", title: Language.get("RoleRank_CustomRoles", alter: "أدوار مخصصة"), color: AdminSurface.primary)
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private func tierFilterChip(id: String, title: String, color: Color? = nil) -> some View {
        let isSelected = viewModel.selectedTierFilter == id

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                viewModel.selectedTierFilter = id
            }
        } label: {
            VStack(spacing: 7) {
                HStack(spacing: 6) {
                    if let color {
                        Circle()
                            .fill(color)
                            .frame(width: 6, height: 6)
                    }

                    Text(title)
                        .font(isSelected ? AdminType.footnoteBold : AdminType.footnote)
                        .foregroundColor(isSelected ? AdminSurface.primary : AdminSurface.secondaryText)
                        .fixedSize(horizontal: true, vertical: false)
                }

                Rectangle()
                    .fill(isSelected ? AdminSurface.primary : Color.clear)
                    .frame(height: 2)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Ranked Authority Register

    private var rankedRolesStream: some View {
        Group {
            if viewModel.isLoading && viewModel.filteredRoles.isEmpty {
                VStack(spacing: 14) {
                    ProgressView().tint(AdminSurface.primary)
                    Text(Language.get("Loading", alter: "جارٍ تحميل مصفوفة الرتب..."))
                        .font(AdminType.callout)
                        .foregroundColor(AdminSurface.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else if viewModel.filteredRoles.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "shield.slash")
                        .font(.system(size: 32))
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(Language.get("NoResults", alter: "لا توجد أدوار مطابقة للبحث أو التصفية"))
                        .font(AdminType.subheadlineBold)
                        .foregroundColor(AdminSurface.primaryText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else {
                let staffUIDs = Set(viewModel.staffMembers.map(\.uid))

                LazyVStack(spacing: 0) {
                    ForEach(viewModel.filteredRoles) { role in
                        SovereignRoleRankCard(
                            role: role,
                            assignedStaffCount: role.assignedStaffUids.intersection(staffUIDs).count,
                            canCreate: viewModel.canCreateRole,
                            canEdit: viewModel.canUpdateRole,
                            canDelete: viewModel.canDeleteRole,
                            onInspectMatrix: {
                                viewModel.inspectingMatrixRole = role
                            },
                            onInspectStaff: {
                                viewModel.inspectingStaffRole = role
                            },
                            onResetToDefault: {
                                promptResetRoleConfirmation(for: role)
                            },
                            onClone: {
                                viewModel.cloningRole = role
                            },
                            onEdit: {
                                viewModel.editingRole = role
                                viewModel.isShowingEditor = true
                            },
                            onDelete: {
                                promptDeleteRoleConfirmation(for: role)
                            }
                        )

                        if role.id != viewModel.filteredRoles.last?.id {
                            Rectangle()
                                .fill(AdminSurface.hairline)
                                .frame(height: 0.5)
                                .padding(.leading, 54)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Reset Role to Default Confirmation (PPAlertHelper)

    private func promptResetRoleConfirmation(for role: PlatformRoleModel) {
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("RoleRank_Reset_Confirm_Title", alter: "استعادة الإعدادات الافتراضية للدور"),
            subtitle: String.localizedStringWithFormat(
                Language.get("RoleRank_Reset_Confirm_Message", alter: "هل أنت متأكد من استعادة الإعدادات الافتراضية للدور '%@'؟ سيتم إلغاء كافة التعديلات والتخصيصات."),
                role.localizedTitle
            ),
            confirmButton: Language.get("RoleRank_Reset_Btn", alter: "استعادة الافتراضي"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "arrow.counterclockwise"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                viewModel.resetRoleToDefault(role: role) { _ in }
            },
            cancelBlock: nil
        )
    }

    // MARK: - Delete Role Confirmation (PPAlertHelper)

    private func promptDeleteRoleConfirmation(for role: PlatformRoleModel) {
        PPAlertHelper.showConfirmation(
            in: nil,
            title: Language.get("RoleRank_Delete_Confirm_Title", alter: "تأكيد حذف الدور المخصص"),
            subtitle: String.localizedStringWithFormat(
                Language.get("RoleRank_Delete_Confirm_Message", alter: "هل أنت متأكد من حذف الدور المخصص '%@'؟ لا يمكن التراجع عن هذه العملية."),
                role.localizedTitle
            ),
            confirmButton: Language.get("Delete", alter: "حذف"),
            cancelButton: Language.get("Cancel", alter: "إلغاء"),
            icon: UIImage(systemName: "trash.fill"),
            confirmBlock: { _, didConfirm in
                guard didConfirm else { return }
                viewModel.deleteCustomRole(role: role) { _ in }
            },
            cancelBlock: nil
        )
    }
}

// MARK: - 7. Rank-spine Role Register Row

private struct SovereignRoleRankCard: View {
    let role: PlatformRoleModel
    let assignedStaffCount: Int
    let canCreate: Bool
    let canEdit: Bool
    let canDelete: Bool
    let onInspectMatrix: () -> Void
    let onInspectStaff: () -> Void
    let onResetToDefault: () -> Void
    let onClone: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    private var provenanceTitle: String {
        if !role.isBuiltIn {
            return Language.get("CustomRole", alter: "مخصص")
        }
        if role.isModifiedBuiltIn {
            return Language.get("SystemRole", alter: "نظامي")
                + " · "
                + Language.get("RoleRank_Modified_Badge", alter: "مُعدّل")
        }
        return Language.get("SystemRole", alter: "نظامي")
    }

    private var hasMoreActions: Bool {
        role.canResetToDefault || canCreate || canEdit || (!role.isBuiltIn && canDelete)
    }

    private var permissionCoverageTitle: String {
        String.localizedStringWithFormat(
            Language.get("RoleRank_PermissionCapacity", alter: "%d of %d permissions (%d%% coverage)"),
            role.permissions.count,
            SecurityPermissionCatalog.shared.totalPermissionsCount,
            Int(role.coveragePercentage * 100)
        )
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 7) {
                Text("#\(role.rank)")
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(AdminSurface.primaryText)

                Capsule()
                    .fill(role.clearanceTier.primaryColor)
                    .frame(width: 2, height: 38)
            }
            .frame(width: 42)

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(role.localizedTitle)
                            .font(AdminType.subheadlineBold)
                            .foregroundColor(AdminSurface.primaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 6) {
                            Circle()
                                .fill(role.clearanceTier.primaryColor)
                                .frame(width: 6, height: 6)

                            Text(role.clearanceTier.title)
                                .font(AdminType.caption)
                                .foregroundColor(AdminSurface.secondaryText)

                            Text("·")
                                .font(AdminType.caption)
                                .foregroundColor(AdminSurface.secondaryText)

                            Text(provenanceTitle)
                                .font(AdminType.caption)
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 4)

                    if hasMoreActions {
                        Menu {
                            if role.canResetToDefault {
                                Button(action: onResetToDefault) {
                                    Label(
                                        Language.get("RoleRank_Reset_Btn", alter: "استعادة الافتراضي"),
                                        systemImage: "arrow.counterclockwise"
                                    ).font(AdminType.footnote)
                                }
                            }

                            if canCreate {
                                Button(action: onClone) {
                                    Label(
                                        Language.get("RoleRank_Copy_Btn", alter: "نسخ لمستوى جديد"),
                                        systemImage: "doc.on.doc"
                                    ).font(AdminType.footnote)
                                }
                            }

                            if canEdit {
                                Button(action: onEdit) {
                                    Label(
                                        Language.get("RoleRank_Edit_Btn", alter: "تعديل الدور"),
                                        systemImage: "pencil"
                                    ).font(AdminType.footnote)
                                }
                            }

                            if !role.isBuiltIn && canDelete {
                                Button(role: .destructive, action: onDelete) {
                                    Label(
                                        Language.get("RoleRank_Delete_Btn", alter: "حذف الدور"),
                                        systemImage: "trash"
                                    ).font(AdminType.footnote)
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(AdminSurface.secondaryText)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(Language.get("More", alter: "المزيد من الإجراءات"))
                    }
                }

                if !role.localizedDesc.isEmpty {
                    Text(role.localizedDesc)
                        .font(AdminType.footnote)
                        .foregroundColor(AdminSurface.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(permissionCoverageTitle)
                        .font(AdminType.caption)
                        .foregroundColor(AdminSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    ProgressView(value: min(max(role.coveragePercentage, 0), 1))
                        .tint(role.clearanceTier.primaryColor)
                        .accessibilityHidden(true)
                }

                HStack(spacing: 14) {
                    Button(action: onInspectMatrix) {
                        Label(
                            Language.get("RoleRank_Inspect_Matrix", alter: "مصفوفة الصلاحيات"),
                            systemImage: "tablecells"
                        )
                        .font(AdminType.footnoteBold)
                        .foregroundColor(AdminSurface.primary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Language.get("RoleRank_Inspect_Matrix", alter: "فحص الصلاحيات الحالية"))

                    Button(action: onInspectStaff) {
                        Text(String.localizedStringWithFormat(
                            Language.get("RoleRank_AssignedStaffCount_Format", alter: "%d موظف"),
                            assignedStaffCount
                        ))
                        .font(AdminType.footnote)
                        .foregroundColor(AdminSurface.secondaryText)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String.localizedStringWithFormat(
                        Language.get("RoleRank_AssignedStaffCount_Format", alter: "%d موظف"),
                        assignedStaffCount
                    ))

                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 16)
        .contentShape(Rectangle())
    }
}

// MARK: - 8. Sheet: Role Permissions Matrix Inspector

public struct RolePermissionsMatrixSheet: View {
    let role: PlatformRoleModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var searchKeyword = ""
    @State private var selectedFilter: GrantFilter = .all
    @State private var expandedModuleKeys: Set<String> = []
    @State private var modules: [PermissionModule] = []
    @State private var catalogKeys: Set<String> = []
    @State private var modulePermissionKeys: Set<String> = []
    @State private var catalogVersion = ""
    @State private var catalogHash = ""
    @State private var isCatalogLoading = true
    @State private var catalogLoadFailed = false

    private enum GrantFilter: String, CaseIterable, Identifiable {
        case all
        case granted
        case notGranted

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return Language.get("Staff_Permission_Filter_All", alter: "الكل")
            case .granted: return Language.get("Staff_Permission_Filter_Granted", alter: "ممنوحة")
            case .notGranted: return Language.get("Staff_Permission_Filter_Not_Granted", alter: "غير ممنوحة")
            }
        }
    }

    private struct PermissionEntry: Identifiable {
        let key: String
        let titleAr: String
        let titleEn: String
        let riskTier: String
        let isProtected: Bool

        var id: String { key }
        var localizedTitle: String { Language.isRTL() ? titleAr : titleEn }
        var isHighImpact: Bool { isProtected || riskTier == "T3" || riskTier == "T4" }
    }

    private struct PermissionModule: Identifiable {
        let key: String
        let titleAr: String
        let titleEn: String
        let permissions: [PermissionEntry]

        var id: String { key }
        var localizedTitle: String { Language.isRTL() ? titleAr : titleEn }
    }

    private var knownGrantedCount: Int {
        role.permissions.intersection(modulePermissionKeys).count
    }

    private var catalogMismatchCount: Int {
        catalogKeys.symmetricDifference(modulePermissionKeys).count
    }

    private var additionalGrantedKeys: [String] {
        role.permissions.subtracting(modulePermissionKeys).sorted()
    }

    private var visibleAdditionalGrants: [String] {
        guard selectedFilter != .notGranted else { return [] }
        let query = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        return additionalGrantedKeys.filter {
            query.isEmpty || $0.localizedCaseInsensitiveContains(query)
        }
    }

    private var filteredModules: [PermissionModule] {
        modules.filter { !visiblePermissions(in: $0).isEmpty }
    }

    public var body: some View {
        ZStack {
                AdminSurface.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    headerView

                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: AdminSpacing.md) {
                            snapshotSummary
                            snapshotProvenance
                            filterBar

                            if isCatalogLoading {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 36)
                            } else if catalogLoadFailed {
                                catalogUnavailableState
                            } else if filteredModules.isEmpty && visibleAdditionalGrants.isEmpty {
                                noResultsState
                            } else {
                                ForEach(filteredModules) { module in
                                    moduleMatrixCard(module: module)
                                }

                                if !visibleAdditionalGrants.isEmpty {
                                    additionalGrantsCard
                                }
                            }
                        }
                        .padding(AdminSpacing.base)
                    }
                }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear(perform: loadCatalogSnapshot)
    }

    private var headerView: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(Language.get("Staff_Permission_Matrix_Title", alter: "مصفوفة صلاحيات الدور"))
                    .font(Font.custom("Beiruti-Bold", size: 17, relativeTo: .headline))
                    .foregroundColor(AdminSurface.primaryText)

                HStack(spacing: 7) {
                    Text(role.localizedTitle)
                        .font(Font.custom("Beiruti-Medium", size: 13, relativeTo: .subheadline))
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(verbatim: "#\(role.rank)")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(role.accentColor)
                        .environment(\.layoutDirection, .leftToRight)
                    Text(role.clearanceTier.shortTitle)
                        .font(Font.custom("Beiruti-Bold", size: 10, relativeTo: .caption))
                        .foregroundColor(role.clearanceTier.primaryColor)
                }
            }

            Spacer(minLength: 8)

            Button(action: { dismiss() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AdminSurface.primaryText)
                    .frame(width: 44, height: 44)
                    .background(AdminSurface.control, in: Circle())
                    .overlay(Circle().strokeBorder(AdminSurface.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Language.get("Close", alter: "إغلاق"))
            .accessibilityIdentifier("admin.role.permissions.close")
        }
        .padding(.horizontal, AdminSpacing.base)
        .padding(.vertical, AdminSpacing.sm)
        .background(AdminSurface.surface)
        .overlay(Rectangle().fill(AdminSurface.hairline).frame(height: 1), alignment: .bottom)
    }

    private var snapshotSummary: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: AdminSpacing.sm) {
                summaryMetric(value: "\(role.permissions.count)", title: Language.get("Staff_Permission_Loaded_Grants", alter: "منح محمّلة"))
                summaryMetric(value: "\(knownGrantedCount) / \(modulePermissionKeys.count)", title: Language.get("Staff_Permission_Catalog_Entries", alter: "مطابقة مع لقطة التطبيق"))
            }
            VStack(spacing: AdminSpacing.sm) {
                summaryMetric(value: "\(role.permissions.count)", title: Language.get("Staff_Permission_Loaded_Grants", alter: "منح محمّلة"))
                summaryMetric(value: "\(knownGrantedCount) / \(modulePermissionKeys.count)", title: Language.get("Staff_Permission_Catalog_Entries", alter: "مطابقة مع لقطة التطبيق"))
            }
        }
    }

    private func summaryMetric(value: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundColor(AdminSurface.primaryText)
                .environment(\.layoutDirection, .leftToRight)
            Text(title)
                .font(Font.custom("Beiruti-Medium", size: 11, relativeTo: .caption))
                .foregroundColor(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(AdminSurface.hairline, lineWidth: 1))
    }

    private var snapshotProvenance: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(AdminSurface.secondaryText)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(Language.get("Staff_Permission_Snapshot_Title", alter: "لقطة الصلاحيات المثبّتة"))
                    .font(Font.custom("Beiruti-Bold", size: 12.5, relativeTo: .subheadline))
                    .foregroundColor(AdminSurface.primaryText)

                Text(Language.get("Staff_Permission_Snapshot_Notice", alter: "عرض للقراءة فقط من نسخة التطبيق؛ لا يمنح أو يلغي أي صلاحية."))
                    .font(Font.custom("Beiruti-Regular", size: 11, relativeTo: .caption))
                    .foregroundColor(AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(verbatim: "\(catalogVersion)  ·  \(String(catalogHash.prefix(10)))")
                    .font(.caption.monospaced())
                    .foregroundColor(AdminSurface.secondaryText)
                    .environment(\.layoutDirection, .leftToRight)
                    .textSelection(.enabled)
                if !catalogKeys.isEmpty && catalogMismatchCount > 0 {
                    Text(String(format: Language.get("Staff_Permission_Snapshot_Mismatch", alter: "توجد مفاتيح لا تتطابق مع مجموعات الصلاحيات المعروضة: %d"), catalogMismatchCount))
                        .font(Font.custom("Beiruti-Medium", size: 10.5, relativeTo: .caption))
                        .foregroundColor(Color(uiColor: .ppWarning))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(AdminSurface.control.opacity(0.62), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(AdminSurface.hairline, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private var filterBar: some View {
        VStack(spacing: AdminSpacing.sm) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(AdminSurface.secondaryText)
                    .accessibilityHidden(true)

                TextField(Language.get("Staff_Permission_Search_Placeholder", alter: "ابحث باسم الصلاحية أو مفتاحها"), text: $searchKeyword)
                    .font(Font.custom("Beiruti-Regular", size: 14, relativeTo: .body))
                    .foregroundColor(AdminSurface.primaryText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .multilineTextAlignment(.leading)
                    .accessibilityLabel(Language.get("Staff_Permission_Search_Placeholder", alter: "ابحث باسم الصلاحية أو مفتاحها"))

                if !searchKeyword.isEmpty {
                    Button {
                        searchKeyword = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(AdminSurface.secondaryText)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Language.get("Staff_Permission_Clear_Search", alter: "مسح البحث"))
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, searchKeyword.isEmpty ? 12 : 2)
            .frame(minHeight: 48)
            .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(AdminSurface.hairline, lineWidth: 1))

            HStack(spacing: 6) {
                ForEach(GrantFilter.allCases) { filter in
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                            selectedFilter = filter
                        }
                    } label: {
                        Text(filter.title)
                            .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption))
                            .foregroundColor(selectedFilter == filter ? Color.white : AdminSurface.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                selectedFilter == filter ? AdminSurface.primary : AdminSurface.surface,
                                in: Capsule()
                            )
                            .overlay(Capsule().strokeBorder(selectedFilter == filter ? Color.clear : AdminSurface.hairline, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(selectedFilter == filter ? Language.get("Selected", alter: "محدد") : "")
                }
            }
        }
    }

    private func moduleMatrixCard(module: PermissionModule) -> some View {
        let grantedCount = module.permissions.filter { role.permissions.contains($0.key) }.count
        let visible = visiblePermissions(in: module)

        return VStack(alignment: .leading, spacing: 0) {
            DisclosureGroup(isExpanded: moduleExpansionBinding(for: module.key)) {
                VStack(spacing: 0) {
                    ForEach(visible) { permission in
                        permissionRow(permission)
                        if permission.id != visible.last?.id {
                            Divider().overlay(AdminSurface.hairline).padding(.leading, 30)
                        }
                    }
                }
                .padding(.top, 8)
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(module.localizedTitle)
                            .font(Font.custom("Beiruti-Bold", size: 14, relativeTo: .body))
                            .foregroundColor(AdminSurface.primaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 6) {
                            Text(verbatim: "\(grantedCount) / \(module.permissions.count)")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundColor(AdminSurface.secondaryText)
                                .environment(\.layoutDirection, .leftToRight)

                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .accessibilityLabel(module.localizedTitle)
            .accessibilityValue("\(grantedCount) / \(module.permissions.count)")
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(AdminSurface.hairline, lineWidth: 1))
    }

    private func permissionRow(_ permission: PermissionEntry) -> some View {
        let isGranted = role.permissions.contains(permission.key)

        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: isGranted ? "checkmark.circle.fill" : "minus.circle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(isGranted ? Color(uiColor: .ppSuccess) : AdminSurface.secondaryText.opacity(0.68))
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(permission.localizedTitle)
                    .font(Font.custom("Beiruti-Medium", size: 13, relativeTo: .body))
                    .foregroundColor(isGranted ? AdminSurface.primaryText : AdminSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Text(permission.key)
                    .font(.caption.monospaced())
                    .foregroundColor(AdminSurface.secondaryText)
                    .environment(\.layoutDirection, .leftToRight)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 4)

            if permission.isHighImpact {
                VStack(spacing: 2) {
                    Text(permission.riskTier)
                        .font(.caption.weight(.bold))
                    if permission.isProtected {
                        Text(Language.get("Staff_Permission_Protected", alter: "محمي"))
                            .font(Font.custom("Beiruti-Bold", size: 9, relativeTo: .caption2))
                    }
                }
                .foregroundColor(permission.riskTier == "T4" || permission.isProtected ? Color(uiColor: .ppError) : Color(uiColor: .ppWarning))
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(
                    (permission.riskTier == "T4" || permission.isProtected ? Color(uiColor: .ppError) : Color(uiColor: .ppWarning)).opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .environment(\.layoutDirection, .leftToRight)
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isGranted ? Language.get("Staff_Permission_Granted_State", alter: "ممنوحة") : Language.get("Staff_Permission_Not_Granted_State", alter: "غير ممنوحة"))
        .accessibilityIdentifier("admin.role.permissions.\(permission.key)")
    }

    private var additionalGrantsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(Language.get("Staff_Permission_Additional_Grants", alter: "منح إضافية خارج اللقطة المحلية"))
                    .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .subheadline))
                    .foregroundColor(AdminSurface.primaryText)
                Spacer()
                Text(verbatim: "\(visibleAdditionalGrants.count)")
                    .font(.caption.monospaced().weight(.bold))
                    .foregroundColor(AdminSurface.secondaryText)
            }

            ForEach(visibleAdditionalGrants, id: \.self) { key in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(Color(uiColor: .ppSuccess))
                        .accessibilityHidden(true)
                    Text(key)
                        .font(.caption.monospaced())
                        .foregroundColor(AdminSurface.primaryText)
                        .environment(\.layoutDirection, .leftToRight)
                        .textSelection(.enabled)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 5)
                .accessibilityElement(children: .combine)
                .accessibilityValue(Language.get("Staff_Permission_Granted_State", alter: "ممنوحة"))
            }
        }
        .padding(14)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color(uiColor: .ppWarning).opacity(0.32), lineWidth: 1))
    }

    private var noResultsState: some View {
        VStack(spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 28, weight: .regular))
                .foregroundColor(AdminSurface.secondaryText)
                .accessibilityHidden(true)

            Text(Language.get("Staff_Permission_No_Results", alter: "لا توجد صلاحيات تطابق البحث"))
                .font(Font.custom("Beiruti-Bold", size: 14, relativeTo: .body))
                .foregroundColor(AdminSurface.primaryText)

            Button {
                searchKeyword = ""
                selectedFilter = .all
            } label: {
                Text(Language.get("Staff_Permission_Clear_Search", alter: "مسح البحث"))
                    .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption))
                    .foregroundColor(AdminSurface.primary)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    private var catalogUnavailableState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Language.get("Staff_Permission_Catalog_Unavailable", alter: "تعذر تحميل لقطة الصلاحيات المحلية"))
                .font(Font.custom("Beiruti-Bold", size: 13, relativeTo: .body))
                .foregroundColor(AdminSurface.primaryText)

            Text(Language.get("Staff_Permission_Raw_Grants_Fallback", alter: "تظل المنح المحمّلة ظاهرة أدناه كمفاتيح خام؛ لا يمكن تأكيد اكتمال لقطة التطبيق."))
                .font(Font.custom("Beiruti-Regular", size: 11, relativeTo: .caption))
                .foregroundColor(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            DisclosureGroup {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(role.permissions.sorted(), id: \.self) { key in
                        Text(key)
                            .font(.caption.monospaced())
                            .foregroundColor(AdminSurface.primaryText)
                            .environment(\.layoutDirection, .leftToRight)
                            .textSelection(.enabled)
                    }
                }
                .padding(.top, 8)
            } label: {
                HStack {
                    Text(Language.get("Staff_Permission_Additional_Grants", alter: "المنح المحمّلة"))
                        .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption))
                    Spacer()
                    Text(verbatim: "\(role.permissions.count)")
                        .font(.caption.monospaced().weight(.bold))
                }
                .foregroundColor(AdminSurface.primaryText)
                .frame(minHeight: 44)
            }

            Button {
                isCatalogLoading = true
                catalogLoadFailed = false
                loadCatalogSnapshot()
            } label: {
                Text(Language.get("Staff_Permission_Retry", alter: "إعادة المحاولة"))
                    .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption))
                    .foregroundColor(AdminSurface.primary)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(Color(uiColor: .ppWarning).opacity(0.32), lineWidth: 1))
    }

    private func visiblePermissions(in module: PermissionModule) -> [PermissionEntry] {
        let query = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let moduleMatches = query.isEmpty ||
            module.key.lowercased().contains(query) ||
            module.titleAr.lowercased().contains(query) ||
            module.titleEn.lowercased().contains(query)

        return module.permissions.filter { permission in
            let matchesQuery = moduleMatches ||
                permission.key.lowercased().contains(query) ||
                permission.titleAr.lowercased().contains(query) ||
                permission.titleEn.lowercased().contains(query)
            let isGranted = role.permissions.contains(permission.key)
            let matchesFilter = selectedFilter == .all ||
                (selectedFilter == .granted && isGranted) ||
                (selectedFilter == .notGranted && !isGranted)
            return matchesQuery && matchesFilter
        }
    }

    private func moduleExpansionBinding(for key: String) -> Binding<Bool> {
        Binding(
            get: { expandedModuleKeys.contains(key) },
            set: { expanded in
                if expanded {
                    expandedModuleKeys.insert(key)
                } else {
                    expandedModuleKeys.remove(key)
                }
            }
        )
    }

    private func loadCatalogSnapshot() {
        let parsedModules = PPStaffPermissionModules().compactMap { rawModule -> PermissionModule? in
            guard let module = rawModule as? [String: Any],
                  let key = module["key"] as? String else { return nil }

            let rawActions = module["actions"] as? [[String: Any]] ?? []
            let permissions = rawActions.compactMap { action -> PermissionEntry? in
                guard let permissionKey = action["key"] as? String else { return nil }
                return PermissionEntry(
                    key: permissionKey,
                    titleAr: action["labelAr"] as? String ?? permissionKey,
                    titleEn: action["labelEn"] as? String ?? permissionKey,
                    riskTier: action["riskTier"] as? String ?? "",
                    isProtected: action["protected"] as? Bool ?? false
                )
            }

            return PermissionModule(
                key: key,
                titleAr: module["labelAr"] as? String ?? key,
                titleEn: module["labelEn"] as? String ?? key,
                permissions: permissions
            )
        }

        let keys = Set(PPStaffAllPermissionKeys().map { String(describing: $0) })
        modules = parsedModules
        catalogKeys = keys
        modulePermissionKeys = Set(parsedModules.flatMap { $0.permissions.map(\.key) })
        catalogVersion = String(describing: PPStaffIAMPolicyVersion)
        catalogHash = String(describing: PPStaffIAMPolicySHA256)
        catalogLoadFailed = parsedModules.isEmpty || keys.isEmpty
        isCatalogLoading = false

        if let firstGrantedModule = parsedModules.first(where: { module in
            module.permissions.contains(where: { role.permissions.contains($0.key) })
        }) {
            expandedModuleKeys.insert(firstGrantedModule.key)
        }
    }
}

// MARK: - 9. Sheet: Role Assigned Staff Roster

public struct RoleAssignedStaffSheet: View {
    let role: PlatformRoleModel
    let staffMembers: [PPStaffDoc]
    @Environment(\.dismiss) private var dismiss

    private var assigned: [PPStaffDoc] {
        staffMembers.filter { role.assignedStaffUids.contains($0.uid) }
    }

    public var body: some View {
        NavigationView {
            ZStack {
                AdminSurface.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(Language.get("RoleRank_Personnel_Roster", alter: "أعضاء الكادر المفوّض"))
                                    .font(Font.custom("Beiruti-Bold", size: 17))
                                    .foregroundColor(AdminSurface.primaryText)
                                Text("(\(assigned.count))")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(role.accentColor)
                            }
                            Text(role.localizedTitle)
                                .font(Font.custom("Beiruti-Medium", size: 12.5))
                                .foregroundColor(role.accentColor)
                        }
                        Spacer()
                        Button(action: { dismiss() }) {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(AdminSurface.primaryText)
                                .frame(width: 36, height: 36)
                                .background(AdminSurface.surface, in: Circle())
                                .overlay(Circle().strokeBorder(Color(uiColor: .ppSurfaceBorder), lineWidth: 0.8))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(AdminSpacing.base)
                    .background(AdminSurface.surface)
                    .overlay(Rectangle().fill(AdminSurface.hairline).frame(height: 1), alignment: .bottom)

                    if assigned.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "person.crop.circle.badge.xmark")
                                .font(.system(size: 40))
                                .foregroundColor(AdminSurface.secondaryText.opacity(0.5))
                            Text(Language.get("RoleRank_NoAssignedStaff", alter: "لا يوجد موظفون مسندون حالياً لهذا الدور"))
                                .font(Font.custom("Beiruti-Bold", size: 15))
                                .foregroundColor(AdminSurface.primaryText)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 10) {
                                ForEach(assigned) { staff in
                                    HStack(spacing: 12) {
                                        ZStack {
                                            Circle()
                                                .fill(role.accentColor.opacity(0.12))
                                                .frame(width: 42, height: 42)
                                            Text(String((staff.displayName ?? staff.email ?? "U").prefix(1)).uppercased())
                                                .font(.system(size: 17, weight: .bold))
                                                .foregroundColor(role.accentColor)
                                        }

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(staff.displayName ?? staff.email ?? staff.uid)
                                                .font(Font.custom("Beiruti-Bold", size: 14.5))
                                                .foregroundColor(AdminSurface.primaryText)

                                            if let email = staff.email, !email.isEmpty {
                                                Text(email)
                                                    .font(.system(size: 11.5))
                                                    .foregroundColor(AdminSurface.secondaryText)
                                            }

                                            Text(staff.uid)
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .foregroundColor(AdminSurface.secondaryText.opacity(0.6))
                                        }

                                        Spacer()

                                        Circle()
                                            .fill(staff.isActive() ? Color(uiColor: .ppSuccess) : Color(uiColor: .ppError))
                                            .frame(width: 8, height: 8)
                                    }
                                    .padding(12)
                                    .background(AdminSurface.surface)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color(uiColor: .ppSurfaceBorder).opacity(0.8), lineWidth: 0.8))
                                }
                            }
                            .padding(AdminSpacing.base)
                        }
                    }
                }
            }
            .navigationBarHidden(true)
        }
        .navigationViewStyle(.stack)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }
}

// MARK: - 10. Sheet: Role Rank & Security Level Editor

public struct RoleRankEditorData: Sendable {
    public var titleAr: String
    public var titleEn: String
    public var descAr: String
    public var descEn: String
    public var rank: Int
    public var tier: SecurityClearanceTier
    public var iconName: String
    public var accentHex: String
    public var permissions: Set<String>
    public var idempotencyKey: String
}

public struct RoleRankEditorSheet: View {
    let existingRole: PlatformRoleModel?
    let onSave: (RoleRankEditorData, @escaping (Bool, String?) -> Void) -> Void
    let onDismiss: () -> Void

    @State private var sessionKey: String = UUID().uuidString
    @State private var titleAr: String = ""
    @State private var titleEn: String = ""
    @State private var descAr: String = ""
    @State private var descEn: String = ""
    @State private var rank: Double = 50
    @State private var tier: SecurityClearanceTier = .tier2
    @State private var iconName: String = "shield.fill"
    @State private var accentHex: String = "#2563EB"
    @State private var selectedPermissions: Set<String> = []
    @State private var isSaving: Bool = false
    @State private var localErrorMessage: String? = nil

    private let availableIcons = [
        "shield.fill", "crown.fill", "gearshape.2.fill", "cube.box.fill",
        "creditcard.fill", "cart.fill", "building.2.fill", "headphones",
        "cross.case.fill", "star.fill", "sparkles", "person.badge.shield.checkmark.fill"
    ]

    private let availableColors = [
        "#B81430", "#D4AF37", "#1472B8", "#2563EB",
        "#0D9488", "#10B981", "#7C3AED", "#EA580C", "#64748B"
    ]

    public init(existingRole: PlatformRoleModel?, onSave: @escaping (RoleRankEditorData, @escaping (Bool, String?) -> Void) -> Void, onDismiss: @escaping () -> Void) {
        self.existingRole = existingRole
        self.onSave = onSave
        self.onDismiss = onDismiss
        _titleAr = State(initialValue: existingRole?.titleAr ?? "")
        _titleEn = State(initialValue: existingRole?.titleEn ?? "")
        _descAr = State(initialValue: existingRole?.descAr ?? "")
        _descEn = State(initialValue: existingRole?.descEn ?? "")
        _rank = State(initialValue: Double(existingRole?.rank ?? 50))
        _tier = State(initialValue: existingRole?.clearanceTier ?? .tier2)
        _iconName = State(initialValue: existingRole?.iconName ?? "shield.fill")
        _accentHex = State(initialValue: existingRole?.accentHex ?? "#2563EB")

        var initialPerms = Set<String>()
        for p in (existingRole?.permissions ?? []) {
            var key = p.trimmingCharacters(in: .whitespacesAndNewlines)
            if key == "pos.credit_terms.issue" { key = "pos.credit.issue" }
            if key == "pos.credit_terms.approve" { key = "pos.credit.approve" }
            if key == "hotel.manage" { key = "hotel.reservations.manage" }
            if !key.isEmpty {
                initialPerms.insert(key)
            }
        }
        _selectedPermissions = State(initialValue: initialPerms)
    }

    public var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                sovereignEditorNavBar

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 16) {
                        if let error = localErrorMessage {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.white)
                                Text(error)
                                    .font(Font.custom("Beiruti-Bold", size: 13))
                                    .foregroundColor(.white)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Button {
                                    withAnimation { localErrorMessage = nil }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(.white.opacity(0.8))
                                }
                            }
                            .padding(12)
                            .background(Color(uiColor: .ppError), in: RoundedRectangle(cornerRadius: 12))
                        }

                        identityCard
                        rankAndClearanceTierCard
                        iconAndThemeCard
                        permissionsMatrixCard
                    }
                    .padding(AdminSpacing.base)
                }
            }
        }
        .navigationBarHidden(true)
        .alert(
            Language.get("Error", alter: "خطأ"),
            isPresented: Binding(
                get: { localErrorMessage != nil },
                set: { if !$0 { localErrorMessage = nil } }
            )
        ) {
            Button(Language.get("OK", alter: "حسناً"), role: .cancel) {
                localErrorMessage = nil
            }
        } message: {
            Text(localErrorMessage ?? "")
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    private var sovereignEditorNavBar: some View {
        AdminSovereignNavigationBar(
            title: existingRole != nil ? Language.get("RoleRank_Editor_Edit_Title", alter: "تعديل الدور المخصص") : Language.get("RoleRank_Editor_Create_Title", alter: "صياغة دور مخصص جديد"),
            subtitle: Language.isRTL() ? "تحديد الصلاحيات ورتبة الوصول" : "Configure clearance & permissions",
            customTopSpacing: 0,
            onBack: onDismiss
        ) {
            Button(action: saveTapped) {
                HStack(spacing: 6) {
                    if isSaving {
                        ProgressView().tint(.white).scaleEffect(0.8)
                    } else {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .heavy))
                        Text(Language.get("Save", alter: "حفظ"))
                            .font(Font.custom("Beiruti-Bold", size: 14))
                    }
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(canSave ? AdminSurface.primary : AdminSurface.secondaryText.opacity(0.3), in: Capsule())
                .shadow(color: canSave ? AdminSurface.primary.opacity(0.32) : Color.clear, radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .disabled(!canSave || isSaving)
        }
    }

    private var canSave: Bool {
        (!titleAr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
         !titleEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
        !selectedPermissions.isEmpty
    }

    private func saveTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        isSaving = true
        localErrorMessage = nil
        let data = RoleRankEditorData(
            titleAr: titleAr,
            titleEn: titleEn,
            descAr: descAr,
            descEn: descEn,
            rank: Int(rank),
            tier: tier,
            iconName: iconName,
            accentHex: accentHex,
            permissions: selectedPermissions,
            idempotencyKey: sessionKey
        )
        onSave(data) { success, error in
            if !success {
                isSaving = false
                localErrorMessage = error ?? Language.get("RoleRank_Save_Failed", alter: "تعذر حفظ الدور المخصص، يرجى المحاولة مرة أخرى")
            }
        }
    }

    // MARK: Identity Card
    private var identityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Language.isRTL() ? "بيانات وهوية الدور" : "Role Identity")
                .font(Font.custom("Beiruti-Bold", size: 14.5))
                .foregroundColor(AdminSurface.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 8) {
                TextField(Language.get("RoleRank_RoleName_Ar", alter: "اسم الدور بالعربية *"), text: $titleAr)
                    .font(Font.custom("Beiruti-Regular", size: 14))
                    .multilineTextAlignment(.leading)
                    .padding(10)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 10))

                TextField(Language.get("RoleRank_RoleName_En", alter: "اسم الدور بالإنجليزية *"), text: $titleEn)
                    .font(Font.custom("Beiruti-Regular", size: 14))
                    .multilineTextAlignment(.leading)
                    .padding(10)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 10))

                TextField(Language.get("RoleRank_RoleDesc_Ar", alter: "وصف المهام والمسؤوليات بالعربية"), text: $descAr)
                    .font(Font.custom("Beiruti-Regular", size: 13))
                    .multilineTextAlignment(.leading)
                    .padding(10)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 10))

                TextField(Language.get("RoleRank_RoleDesc_En", alter: "وصف المهام والمسؤوليات بالإنجليزية"), text: $descEn)
                    .font(Font.custom("Beiruti-Regular", size: 13))
                    .multilineTextAlignment(.leading)
                    .padding(10)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
        .background(AdminSurface.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: Rank and Clearance Tier Card
    private var rankAndClearanceTierCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(Language.get("RoleRank_RankSlider_Title", alter: "الرتبة التسلسلية (١ - ٩٩)"))
                    .font(Font.custom("Beiruti-Bold", size: 14.5))
                    .foregroundColor(AdminSurface.primaryText)
                Spacer()
                Text("#\(Int(rank))")
                    .font(.system(size: 16, weight: .black, design: .monospaced))
                    .foregroundColor(tier.primaryColor)
            }

            Slider(value: $rank, in: 1...99, step: 1) {
                Text("Rank")
            }
            .tint(tier.primaryColor)
            .onChange(of: rank) { newRank in
                tier = SecurityClearanceTier.tierForRank(Int(newRank))
            }

            Text(tier.title)
                .font(Font.custom("Beiruti-Bold", size: 13))
                .foregroundColor(tier.primaryColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(tier.primaryColor.opacity(0.12), in: Capsule())

            Text(tier.localizedDescription)
                .font(Font.custom("Beiruti-Regular", size: 12))
                .foregroundColor(AdminSurface.secondaryText)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(AdminSurface.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: Icon & Theme Card
    private var iconAndThemeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Language.get("RoleRank_Color_Select_Title", alter: "اللون المميز والأيقونة"))
                .font(Font.custom("Beiruti-Bold", size: 14.5))
                .foregroundColor(AdminSurface.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Icons
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(availableIcons, id: \.self) { icon in
                        let isSelected = iconName == icon
                        Button {
                            iconName = icon
                        } label: {
                            Image(systemName: icon)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(isSelected ? .white : AdminSurface.primaryText)
                                .frame(width: 38, height: 38)
                                .background(isSelected ? Color(hex: accentHex) : AdminSurface.background, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Colors
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(availableColors, id: \.self) { hex in
                        let isSelected = accentHex == hex
                        Button {
                            accentHex = hex
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 28, height: 28)
                                .overlay(
                                    Circle().strokeBorder(isSelected ? Color.white : Color.clear, lineWidth: 2)
                                )
                                .shadow(color: Color(hex: hex).opacity(isSelected ? 0.5 : 0), radius: 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(AdminSurface.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: Permissions Matrix Card
    private var permissionsMatrixCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(Language.get("RoleRank_Permissions_Select_Title", alter: "تفويض الصلاحيات (١٨ وحدة)"))
                    .font(Font.custom("Beiruti-Bold", size: 14.5))
                    .foregroundColor(AdminSurface.primaryText)
                Spacer()
                Text("\(selectedPermissions.count) / \(SecurityPermissionCatalog.shared.totalPermissionsCount)")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(uiColor: .ppPrimary))
            }

            // Rapid Presets
            HStack(spacing: 8) {
                presetButton(title: Language.get("RoleRank_Preset_Full", alter: "تفويض كامل")) {
                    selectedPermissions = Set(SecurityPermissionCatalog.shared.allPermissions.map { $0.key })
                }
                presetButton(title: Language.get("RoleRank_Preset_Ops", alter: "عمليات ومخزون")) {
                    selectedPermissions = Set([
                        "dashboard.view", "stock.view", "stock.manage", "pos.view", "pos.sell", "pos.credit.read", "pos.credit_terms.manage", "pos.credit.issue", "delivery.view", "branches.view"
                    ])
                }
                presetButton(title: Language.get("RoleRank_Preset_ReadOnly", alter: "رصد فقط")) {
                    selectedPermissions = Set(["dashboard.view", "reports.view"])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Module Checkboxes
            VStack(spacing: 10) {
                ForEach(SecurityPermissionCatalog.shared.modules) { module in
                    let allGranted = module.permissions.allSatisfy { selectedPermissions.contains($0.key) }
                    let anyGranted = module.permissions.contains { selectedPermissions.contains($0.key) }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Button {
                                if allGranted {
                                    for p in module.permissions { selectedPermissions.remove(p.key) }
                                } else {
                                    for p in module.permissions { selectedPermissions.insert(p.key) }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: allGranted ? "checkmark.square.fill" : (anyGranted ? "minus.square.fill" : "square"))
                                        .foregroundColor(anyGranted ? Color(uiColor: .ppPrimary) : AdminSurface.secondaryText)
                                    Text(module.localizedTitle)
                                        .font(Font.custom("Beiruti-Bold", size: 13))
                                        .foregroundColor(AdminSurface.primaryText)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .buttonStyle(.plain)

                            Spacer()
                        }

                        ForEach(module.permissions) { perm in
                            let checked = selectedPermissions.contains(perm.key)
                            Button {
                                if checked {
                                    selectedPermissions.remove(perm.key)
                                } else {
                                    selectedPermissions.insert(perm.key)
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 13))
                                        .foregroundColor(checked ? Color(uiColor: .ppPrimary) : AdminSurface.secondaryText.opacity(0.5))
                                    Text(perm.localizedTitle)
                                        .font(Font.custom("Beiruti-Regular", size: 12))
                                        .foregroundColor(checked ? AdminSurface.primaryText : AdminSurface.secondaryText)
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                }
                                .padding(.leading, 18)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .padding(14)
        .background(AdminSurface.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func presetButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: {
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        }) {
            Text(title)
                .font(Font.custom("Beiruti-Bold", size: 11))
                .foregroundColor(Color(uiColor: .ppPrimary))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color(uiColor: .ppPrimary).opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 11. NextGen V7 Sheet: Role Clone & Re-tiering Studio

public struct RoleCloneSheet: View {
    let sourceRole: PlatformRoleModel
    let onSave: (RoleRankEditorData, @escaping (Bool, String?) -> Void) -> Void
    let onDismiss: () -> Void

    @State private var sessionKey: String = UUID().uuidString
    @State private var titleAr: String
    @State private var titleEn: String
    @State private var descAr: String
    @State private var descEn: String
    @State private var rank: Double
    @State private var targetTier: SecurityClearanceTier
    @State private var iconName: String
    @State private var accentHex: String
    @State private var selectedPermissions: Set<String>
    @State private var isSaving: Bool = false
    @State private var localErrorMessage: String? = nil
    @State private var isPermissionsExpanded: Bool = false

    private let availableIcons = [
        "doc.on.doc.fill", "shield.fill", "crown.fill", "gearshape.2.fill", "cube.box.fill",
        "creditcard.fill", "cart.fill", "building.2.fill", "headphones",
        "star.fill", "sparkles", "person.badge.shield.checkmark.fill", "eye.fill"
    ]

    private let availableColors = [
        "#B81430", "#D4AF37", "#1472B8", "#2563EB",
        "#0D9488", "#10B981", "#7C3AED", "#EA580C", "#64748B"
    ]

    public init(sourceRole: PlatformRoleModel, onSave: @escaping (RoleRankEditorData, @escaping (Bool, String?) -> Void) -> Void, onDismiss: @escaping () -> Void) {
        self.sourceRole = sourceRole
        self.onSave = onSave
        self.onDismiss = onDismiss

        let suffixAr = Language.get("RoleRank_Clone_Name_Suffix_Ar", alter: "(نسخة)")
        let suffixEn = Language.get("RoleRank_Clone_Name_Suffix_En", alter: "(Copy)")
        _titleAr = State(initialValue: "\(sourceRole.titleAr) \(suffixAr)")
        _titleEn = State(initialValue: "\(sourceRole.titleEn) \(suffixEn)")
        _descAr = State(initialValue: sourceRole.descAr)
        _descEn = State(initialValue: sourceRole.descEn)
        _rank = State(initialValue: Double(sourceRole.rank))
        _targetTier = State(initialValue: sourceRole.clearanceTier)
        _iconName = State(initialValue: sourceRole.iconName)
        _accentHex = State(initialValue: sourceRole.accentHex ?? "#2563EB")

        var perms = Set<String>()
        for p in sourceRole.permissions {
            var key = p.trimmingCharacters(in: .whitespacesAndNewlines)
            if key == "pos.credit_terms.issue" { key = "pos.credit.issue" }
            if key == "pos.credit_terms.approve" { key = "pos.credit.approve" }
            if key == "hotel.manage" { key = "hotel.reservations.manage" }
            if !key.isEmpty { perms.insert(key) }
        }
        _selectedPermissions = State(initialValue: perms)
    }

    public var body: some View {
        ZStack {
            AdminSurface.background.ignoresSafeArea()

            VStack(spacing: 0) {
                cloneNavBar

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 16) {
                        if let error = localErrorMessage {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.white)
                                Text(error)
                                    .font(Font.custom("Beiruti-Bold", size: 13))
                                    .foregroundColor(.white)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Button {
                                    withAnimation { localErrorMessage = nil }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(.white.opacity(0.8))
                                }
                            }
                            .padding(12)
                            .background(Color(uiColor: .ppError), in: RoundedRectangle(cornerRadius: 12))
                        }

                        sourceHeroBanner
                        tierSelectorGrid
                        rankSliderCard
                        identityCard
                        iconAndThemeCard
                        permissionsMatrixCard
                    }
                    .padding(AdminSpacing.base)
                    .padding(.bottom, 24)
                }
            }
        }
        .navigationBarHidden(true)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
    }

    // MARK: - Navigation Bar
    private var cloneNavBar: some View {
        AdminSovereignNavigationBar(
            title: Language.get("RoleRank_Copy_Sheet_Title", alter: "نسخ الدور لمستوى جديد"),
            subtitle: Language.get("RoleRank_Copy_Sheet_Subtitle", alter: "استنساخ الصلاحيات وتعيين اسم ومستوى أمني جديد"),
            customTopSpacing: 0,
            onBack: onDismiss
        ) {
            Button(action: saveTapped) {
                HStack(spacing: 6) {
                    if isSaving {
                        ProgressView().tint(.white).scaleEffect(0.8)
                    } else {
                        Image(systemName: "plus.square.on.square")
                            .font(.system(size: 12, weight: .heavy))
                        Text(Language.get("RoleRank_Create_Copy_Action", alter: "إنشاء الدور المنسوخ"))
                            .font(Font.custom("Beiruti-Bold", size: 13.5))
                    }
                }
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(canSave ? AdminSurface.primary : AdminSurface.secondaryText.opacity(0.3), in: Capsule())
                .shadow(color: canSave ? AdminSurface.primary.opacity(0.32) : Color.clear, radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .disabled(!canSave || isSaving)
        }
    }

    private var canSave: Bool {
        (!titleAr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
         !titleEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) &&
        !selectedPermissions.isEmpty
    }

    private func saveTapped() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        isSaving = true
        localErrorMessage = nil
        let data = RoleRankEditorData(
            titleAr: titleAr,
            titleEn: titleEn,
            descAr: descAr,
            descEn: descEn,
            rank: Int(rank),
            tier: targetTier,
            iconName: iconName,
            accentHex: accentHex,
            permissions: selectedPermissions,
            idempotencyKey: sessionKey
        )
        onSave(data) { success, error in
            if !success {
                isSaving = false
                localErrorMessage = error ?? Language.get("RoleRank_Save_Failed", alter: "تعذر حفظ الدور المخصص، يرجى المحاولة مرة أخرى")
            }
        }
    }

    // MARK: - Source Role Hero Banner
    private var sourceHeroBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(sourceRole.accentColor.opacity(0.14))
                    .frame(width: 46, height: 46)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(sourceRole.accentColor.opacity(0.4), lineWidth: 1)
                    )

                VStack(spacing: 0) {
                    Image(systemName: sourceRole.iconName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(sourceRole.accentColor)
                    Text("#\(sourceRole.rank)")
                        .font(.system(size: 12, weight: .black, design: .monospaced))
                        .foregroundColor(sourceRole.accentColor)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(Language.get("RoleRank_Source_Role", alter: "الدور المصدر"))
                        .font(Font.custom("Beiruti-Medium", size: 10.5))
                        .foregroundColor(AdminSurface.secondaryText)
                    Text("•")
                        .font(.system(size: 10))
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(sourceRole.clearanceTier.shortName)
                        .font(Font.custom("Beiruti-Bold", size: 10.5))
                        .foregroundColor(sourceRole.clearanceTier.primaryColor)
                }

                Text(sourceRole.localizedTitle)
                    .font(Font.custom("Beiruti-Bold", size: 15))
                    .foregroundColor(AdminSurface.primaryText)
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 4) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 11, weight: .bold))
                Text(String.localizedStringWithFormat(
                    Language.get("RoleRank_PermissionCapacity", alter: "%d صلاحية"),
                    selectedPermissions.count,
                    SecurityPermissionCatalog.shared.totalPermissionsCount,
                    Int(sourceRole.coveragePercentage * 100)
                ))
                .font(Font.custom("Beiruti-Bold", size: 11))
            }
            .foregroundColor(Color(uiColor: .ppPrimary))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(uiColor: .ppPrimary).opacity(0.10), in: Capsule())
        }
        .padding(14)
        .background(AdminSurface.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(sourceRole.accentColor.opacity(0.25), lineWidth: 1)
        )
    }

    // MARK: - Target Clearance Tier Selector Grid
    private var tierSelectorGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Language.get("RoleRank_Target_Tier", alter: "المستوى الأمني المستهدف"))
                    .font(Font.custom("Beiruti-Bold", size: 14.5))
                    .foregroundColor(AdminSurface.primaryText)
                Text(Language.get("RoleRank_Select_Tier_Hint", alter: "اختر المستوى الأمني لمعايرة الرتبة والحد الأدنى للوصول تلقائياً"))
                    .font(Font.custom("Beiruti-Regular", size: 12))
                    .foregroundColor(AdminSurface.secondaryText)
            }

            VStack(spacing: 8) {
                ForEach(SecurityClearanceTier.allCases) { tier in
                    let isSelected = targetTier == tier
                    Button {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) {
                            targetTier = tier
                            rank = Double(tier.defaultRankFloor)
                        }
                        UISelectionFeedbackGenerator().selectionChanged()
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                Circle()
                                    .fill(tier.primaryColor.opacity(isSelected ? 0.20 : 0.10))
                                    .frame(width: 38, height: 38)
                                Image(systemName: tier.iconName)
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(tier.primaryColor)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(tier.title)
                                        .font(Font.custom("Beiruti-Bold", size: 14))
                                        .foregroundColor(AdminSurface.primaryText)

                                    Text("#\(tier.defaultRankFloor)+")
                                        .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                                        .foregroundColor(tier.primaryColor)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(tier.primaryColor.opacity(0.12), in: Capsule())
                                }

                                Text(tier.localizedDescription)
                                    .font(Font.custom("Beiruti-Regular", size: 11.5))
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }

                            Spacer()

                            ZStack {
                                Circle()
                                    .fill(isSelected ? tier.primaryColor : AdminSurface.background)
                                    .frame(width: 22, height: 22)
                                    .overlay(
                                        Circle().strokeBorder(isSelected ? Color.clear : AdminSurface.hairline, lineWidth: 1.5)
                                    )
                                if isSelected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .black))
                                        .foregroundColor(.white)
                                }
                            }
                        }
                        .padding(12)
                        .background(AdminSurface.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(isSelected ? tier.primaryColor : Color(uiColor: .ppSurfaceBorder).opacity(0.7), lineWidth: isSelected ? 1.8 : 0.8)
                        )
                        .shadow(color: isSelected ? tier.primaryColor.opacity(0.16) : Color.clear, radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(AdminSurface.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Rank Slider Card
    private var rankSliderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(Language.get("RoleRank_RankSlider_Title", alter: "الرتبة التسلسلية (١ - ٩٩)"))
                    .font(Font.custom("Beiruti-Bold", size: 14.5))
                    .foregroundColor(AdminSurface.primaryText)
                Spacer()
                Text("#\(Int(rank))")
                    .font(.system(size: 16, weight: .black, design: .monospaced))
                    .foregroundColor(targetTier.primaryColor)
            }

            Slider(value: $rank, in: 1...99, step: 1) {
                Text("Rank")
            }
            .tint(targetTier.primaryColor)

            HStack {
                Text(targetTier.title)
                    .font(Font.custom("Beiruti-Bold", size: 12))
                    .foregroundColor(targetTier.primaryColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(targetTier.primaryColor.opacity(0.12), in: Capsule())

                Spacer()

                Text(Language.get("RoleRank_RankSlider_Hint", alter: "تحدد الرتبة أولوية القيادة"))
                    .font(Font.custom("Beiruti-Regular", size: 11))
                    .foregroundColor(AdminSurface.secondaryText)
            }
        }
        .padding(14)
        .background(AdminSurface.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - New Role Identity Card
    private var identityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Language.isRTL() ? "اسم وبيانات الدور المنسوخ" : "New Role Identity")
                .font(Font.custom("Beiruti-Bold", size: 14.5))
                .foregroundColor(AdminSurface.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 8) {
                TextField(Language.get("RoleRank_RoleName_Ar", alter: "اسم الدور بالعربية *"), text: $titleAr)
                    .font(Font.custom("Beiruti-Regular", size: 14))
                    .multilineTextAlignment(.leading)
                    .padding(10)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 10))

                TextField(Language.get("RoleRank_RoleName_En", alter: "اسم الدور بالإنجليزية *"), text: $titleEn)
                    .font(Font.custom("Beiruti-Regular", size: 14))
                    .multilineTextAlignment(.leading)
                    .padding(10)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 10))

                TextField(Language.get("RoleRank_RoleDesc_Ar", alter: "وصف المهام والمسؤوليات بالعربية"), text: $descAr)
                    .font(Font.custom("Beiruti-Regular", size: 13))
                    .multilineTextAlignment(.leading)
                    .padding(10)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 10))

                TextField(Language.get("RoleRank_RoleDesc_En", alter: "وصف المهام والمسؤوليات بالإنجليزية"), text: $descEn)
                    .font(Font.custom("Beiruti-Regular", size: 13))
                    .multilineTextAlignment(.leading)
                    .padding(10)
                    .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
        .background(AdminSurface.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Icon & Theme Card
    private var iconAndThemeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Language.get("RoleRank_Color_Select_Title", alter: "اللون المميز والأيقونة"))
                .font(Font.custom("Beiruti-Bold", size: 14.5))
                .foregroundColor(AdminSurface.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Icons
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(availableIcons, id: \.self) { icon in
                        let isSelected = iconName == icon
                        Button {
                            iconName = icon
                        } label: {
                            Image(systemName: icon)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(isSelected ? .white : AdminSurface.primaryText)
                                .frame(width: 38, height: 38)
                                .background(isSelected ? Color(hex: accentHex) : AdminSurface.background, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Colors
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(availableColors, id: \.self) { hex in
                        let isSelected = accentHex == hex
                        Button {
                            accentHex = hex
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 28, height: 28)
                                .overlay(
                                    Circle().strokeBorder(isSelected ? Color.white : Color.clear, lineWidth: 2)
                                )
                                .shadow(color: Color(hex: hex).opacity(isSelected ? 0.5 : 0), radius: 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(AdminSurface.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Permissions Matrix Card
    private var permissionsMatrixCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(Language.get("RoleRank_Inherited_Perms", alter: "الصلاحيات المنسوخة"))
                    .font(Font.custom("Beiruti-Bold", size: 14.5))
                    .foregroundColor(AdminSurface.primaryText)
                Spacer()
                Text("\(selectedPermissions.count) / \(SecurityPermissionCatalog.shared.totalPermissionsCount)")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(Color(uiColor: .ppPrimary))
            }

            // Presets
            HStack(spacing: 8) {
                presetButton(title: Language.get("RoleRank_Preset_Full", alter: "تفويض كامل")) {
                    selectedPermissions = Set(SecurityPermissionCatalog.shared.allPermissions.map { $0.key })
                }
                presetButton(title: Language.get("RoleRank_Preset_Ops", alter: "عمليات ومخزون")) {
                    selectedPermissions = Set([
                        "dashboard.view", "stock.view", "stock.manage", "pos.view", "pos.sell", "pos.credit.read", "pos.credit_terms.manage", "pos.credit.issue", "delivery.view", "branches.view"
                    ])
                }
                presetButton(title: Language.get("RoleRank_Preset_ReadOnly", alter: "رصد فقط")) {
                    selectedPermissions = Set(["dashboard.view", "reports.view"])
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Disclosure toggle to inspect/customize
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    isPermissionsExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isPermissionsExpanded ? "chevron.up.circle.fill" : "slider.horizontal.3")
                        .font(.system(size: 12, weight: .semibold))
                    Text(isPermissionsExpanded ? (Language.isRTL() ? "إخفاء تفاصيل الصلاحيات" : "Collapse Permissions") : (Language.isRTL() ? "تخصيص وتعديل الصلاحيات الفردية" : "Customize Specific Permissions"))
                        .font(Font.custom("Beiruti-Bold", size: 12))
                    Spacer()
                }
                .foregroundColor(Color(uiColor: .ppPrimary))
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)

            if isPermissionsExpanded {
                VStack(spacing: 10) {
                    ForEach(SecurityPermissionCatalog.shared.modules) { module in
                        let allGranted = module.permissions.allSatisfy { selectedPermissions.contains($0.key) }
                        let anyGranted = module.permissions.contains { selectedPermissions.contains($0.key) }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Button {
                                    if allGranted {
                                        for p in module.permissions { selectedPermissions.remove(p.key) }
                                    } else {
                                        for p in module.permissions { selectedPermissions.insert(p.key) }
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: allGranted ? "checkmark.square.fill" : (anyGranted ? "minus.square.fill" : "square"))
                                            .foregroundColor(anyGranted ? Color(uiColor: .ppPrimary) : AdminSurface.secondaryText)
                                        Text(module.localizedTitle)
                                            .font(Font.custom("Beiruti-Bold", size: 13))
                                            .foregroundColor(AdminSurface.primaryText)
                                            .multilineTextAlignment(.leading)
                                    }
                                }
                                .buttonStyle(.plain)

                                Spacer()
                            }

                            ForEach(module.permissions) { perm in
                                let checked = selectedPermissions.contains(perm.key)
                                Button {
                                    if checked {
                                        selectedPermissions.remove(perm.key)
                                    } else {
                                        selectedPermissions.insert(perm.key)
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 13))
                                            .foregroundColor(checked ? Color(uiColor: .ppPrimary) : AdminSurface.secondaryText.opacity(0.5))
                                        Text(perm.localizedTitle)
                                            .font(Font.custom("Beiruti-Regular", size: 12))
                                            .foregroundColor(checked ? AdminSurface.primaryText : AdminSurface.secondaryText)
                                            .multilineTextAlignment(.leading)
                                        Spacer()
                                    }
                                    .padding(.leading, 18)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(10)
                        .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
        .padding(14)
        .background(AdminSurface.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func presetButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: {
            UISelectionFeedbackGenerator().selectionChanged()
            action()
        }) {
            Text(title)
                .font(Font.custom("Beiruti-Bold", size: 11))
                .foregroundColor(Color(uiColor: .ppPrimary))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color(uiColor: .ppPrimary).opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
