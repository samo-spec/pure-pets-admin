import Foundation

enum AttentionSeverity: Int, Equatable, Comparable {
    case critical = 0
    case actionRequired = 1
    case watch = 2
    case normal = 3

    static func < (lhs: AttentionSeverity, rhs: AttentionSeverity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum OperationalHealth: Equatable {
    case stable
    case attention(Int)
    case partial(Int)
}

struct AttentionItem: Identifiable, Equatable {
    let id: String
    let domain: String
    let severity: AttentionSeverity
    let titleKey: String
    let detailKey: String
    let count: Int
    let symbol: String
    let route: AdminRoute
    let occurredAt: Date?
    let entityID: String?
    let requiredPermissions: [String]
}

struct OperationsSnapshot: Equatable {
    let activeOrders: Int?
    let awaitingFulfillment: Int?
    let activeDeliveries: Int?
    let pendingProviderApplications: Int?
}

struct BusinessSnapshot: Equatable {
    let listings: Int?
    let users: Int?
    let accessories: Int?
}

/// Immutable display fields only. The authorized payments route reloads the
/// current record on selection. No raw payment or customer documents persist here.
struct AdminDeskOrder: Identifiable, Equatable {
    let id: String
    let reference: String
    let customer: String
    let thumbnail: String?
    let area: String?
    let workflowKey: String
    let parcelTitle: String?
    let amount: String

    @MainActor
    init(_ record: PPPaymentAdminRecord) {
        id = record.orderId
        reference = record.displayOrderReference()
        customer = (record.userDisplayName as String? ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let items = record.officialOrderItems as? [[String: Any]] ?? []
        thumbnail = items.first.flatMap { AdminOrderItemSnapshot.imageURL($0) }
        // Project only the district used by the wide order row. Keep street,
        // recipient contact details and the address snapshot in order details.
        let shipping = record.shippingAddressSnapshot as? [String: Any]
        area = (shipping?["area"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        workflowKey = record.workflowStatusKey()
        parcelTitle = record.parcelProgressTitle
            ?? record.singleParcelStatus.map { PPPaymentAdminDisplayTitleForOrderStatus($0) }
        let total = PaymentListFormatters.formatCurrency(
            record.reviewedTotal?.doubleValue ?? record.totalAmount, currencyCode: record.currency
        )
        amount = record.reviewedTotal == nil ? total : Language.get("OrderReview_revised", alter: nil) + " " + total
    }
}

struct AdminCommandSnapshot: Equatable {
    let generatedAt: Date
    let health: OperationalHealth
    let attentionItems: [AttentionItem]
    let operations: OperationsSnapshot
    let business: BusinessSnapshot
    let requestedAreas: [String]
    let failedAreas: [String]
    let partialAreas: [String]
    var recentOrders: [AdminDeskOrder] = []
    var deskBranchID: String?

    var degradedAreas: [String] {
        failedAreas + partialAreas.filter { !failedAreas.contains($0) }
    }

    var hasAvailableData: Bool {
        [
            operations.activeOrders,
            operations.awaitingFulfillment,
            operations.activeDeliveries,
            operations.pendingProviderApplications,
            business.listings,
            business.users,
            business.accessories,
        ].contains { $0 != nil }
    }
}

struct CommandMetric: Identifiable, Equatable {
    let id: String
    let titleKey: String
    let value: Int?
    let symbol: String
    let route: AdminRoute?
}
