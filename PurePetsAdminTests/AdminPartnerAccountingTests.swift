import XCTest
@testable import PurePetsAdmin

final class AdminPartnerAccountingTests: XCTestCase {
    private let totals: [[AnyHashable: Any]] = [
        ["currency": "EGP", "totalSales": 100.0, "platformShare": 10.0, "providerNet": 90.0, "pendingBalance": 90.0],
        ["currency": "KWD", "totalSales": 4.125, "platformShare": 0.125, "providerNet": 4.0, "settledBalance": 4.0],
        ["currency": "EGP", "voidedSales": 70.0, "voidedPlatformShare": 7.0],
        ["totalSales": 999999.0]
    ]

    func testCurrencyIsolationAlsoAppliesToVoidsAndSettlements() {
        let egp = ProviderLedgerSummary.parse(from: totals, currency: "EGP", rowCount: 2)
        XCTAssertEqual(egp.currency, "EGP")
        XCTAssertEqual(egp.totalSales, 100)
        XCTAssertEqual(egp.platformShare, 10)
        XCTAssertEqual(egp.providerNet, 90)
        XCTAssertEqual(egp.pendingBalance, 90)
        XCTAssertEqual(egp.voidedSales, 70)
        XCTAssertEqual(egp.voidedPlatformShare, 7)
        XCTAssertEqual(egp.settledBalance, 0)
        let kwd = ProviderLedgerSummary.parse(from: totals, currency: "KWD", rowCount: 1)
        XCTAssertEqual(kwd.totalSales, 4.125)
        XCTAssertEqual(kwd.settledBalance, 4)
        XCTAssertEqual(kwd.pendingBalance, 0)
        XCTAssertEqual(kwd.voidedSales, 0)
    }

    func testMissingCurrencyNeverFallsBackToOtherTotals() {
        let empty = ProviderLedgerSummary.parse(from: totals, currency: "SAR", rowCount: 0)
        XCTAssertEqual(empty.totalSales, 0)
        XCTAssertEqual(empty.count, 0)
        XCTAssertEqual(empty.pendingBalance, 0)
    }

    func testCanonicalZeroCommissionOverridesLegacyRate() {
        let legacy = PPProviderPlan(dictionary: ["commissionRate": 12.5], documentID: "legacy")
        XCTAssertEqual(legacy.commissionRate, 12.5)
        let zero = PPProviderPlan(dictionary: ["commissionRate": 12.5, "platformCommissionRate": 0], documentID: "free")
        XCTAssertEqual(zero.commissionRate, 0)
    }

    func testTransferInputUsesTrimmedUTF16LengthsAndSafeLineBreaks() {
        let valid = ProviderTransferFields(reference: " A ", notes: "  حساب\r\nمؤكد  ")
        XCTAssertTrue(valid.valid)
        XCTAssertEqual(valid.reference, "A")
        XCTAssertEqual(valid.notes, "حساب\nمؤكد")
        let reference = String(repeating: "A", count: 180)
        let notes = String(repeating: "س", count: 700)
        XCTAssertTrue(ProviderTransferFields(reference: reference, notes: notes).valid)
        XCTAssertFalse(ProviderTransferFields(reference: reference + "A", notes: notes).valid)
        XCTAssertFalse(ProviderTransferFields(reference: "A", notes: notes + "س").valid)
        XCTAssertFalse(ProviderTransferFields(reference: "A\nB", notes: "abc").valid)
        XCTAssertFalse(ProviderTransferFields(reference: " ", notes: "abc").valid)
        XCTAssertFalse(ProviderTransferFields(reference: "A", notes: "ab ").valid)
        XCTAssertFalse(ProviderTransferFields(reference: "A", notes: "ab\tc").valid)
    }

    func testTransferKeepsSelectedOwnerAndProfile() {
        let payout: [String: Any] = ["providerID": "provider", "profileId": "profile", "currency": "KWD",
            "settlementId": "settlement", "status": "completed", "netPayoutAmount": 12.345,
            "hasReceipt": true, "entryCount": 2, "settledAt": "2026-12-29T02:08:30.000Z",
            "transferReference": "transfer", "paymentMethod": "wallet"]
        let item = ProviderPayoutRecord(payout, provider: "provider", profile: "profile")
        XCTAssertEqual(item?.net, 12.345)
        XCTAssertEqual(item?.currency, "KWD")
        XCTAssertEqual(item?.reference, "transfer")
        XCTAssertEqual(item?.hasReceipt, true)
        XCTAssertNotNil(item?.date)
        XCTAssertNil(ProviderPayoutRecord(payout, provider: "foreign", profile: "profile"))
        XCTAssertNil(ProviderPayoutRecord(payout, provider: "provider", profile: "other"))
    }

    func testFeatureEditsKeepIdentityAndDisableState() {
        var draft = PlanFeatureDraft(["featureId": "quota", "featureKey": "bookings", "enabled": false,
                                      "title": ["en": "Bookings", "ar": "الحجوزات"], "limitValue": "8"])
        XCTAssertTrue(draft.valid)
        draft.arabic = "عدد الحجوزات"
        let update = draft.payload(at: 3)
        XCTAssertEqual(update["featureId"] as? String, "quota")
        XCTAssertEqual(update["enabled"] as? Bool, false)
        XCTAssertEqual(update["limitValue"] as? String, "8")
        XCTAssertEqual(update["sortOrder"] as? Int, 3)
        draft.key = " "
        XCTAssertFalse(draft.valid)
    }
}
