import XCTest
@testable import PurePetsAdmin

final class AdminPartnerAccountingTests: XCTestCase {
    private let totals: [[AnyHashable: Any]] = [
        ["currency": "EGP", "totalSales": 100.0, "platformShare": 10.0, "providerNet": 90.0, "pendingBalance": 90.0],
        ["currency": "KWD", "totalSales": 4.125, "platformShare": 0.125, "providerNet": 4.0, "settledBalance": 4.0],
        ["currency": "EGP", "voidedSales": 70.0, "voidedPlatformShare": 7.0],
        ["totalSales": 999999.0]
    ]

    func testLedgerRequiresBalancedSignedEntriesForTheCurrentProvider() {
        var entry: [String: Any] = [
            "providerID": "partner", "profileId": "shop", "id": "sale", "ledgerId": "sale",
            "ledgerType": "provider_sale_commission", "immutable": true,
            "status": "pending", "currency": "KWD", "grossSaleAmount": 4.125,
            "platformCommissionAmount": 0.125, "providerNetAmount": 4,
            "commissionRatePercent": 3.03, "commissionLines": [["itemId": "sku", "rateBps": 303]]
        ]
        func valid() -> Bool { PartnerLedgerContract.eligible(entry, provider: "partner") }
        XCTAssertTrue(valid())
        XCTAssertFalse(PartnerLedgerContract.eligible(entry, provider: "other"))
        entry["providerNetAmount"] = 4.001
        XCTAssertFalse(valid())
        entry["providerNetAmount"] = 4
        entry["ledgerType"] = "provider_refund"
        entry["refundOf"] = "prior"
        XCTAssertFalse(valid())
        entry["grossSaleAmount"] = -4.125
        entry["providerNetAmount"] = -4
        entry["platformCommissionAmount"] = -0.125
        XCTAssertTrue(valid())
        entry["refundOf"] = nil
        XCTAssertFalse(valid())
        entry["refundOf"] = "prior"
        entry["commissionLines"] = [["itemId": "sku", "rateBps": 10_001]]
        XCTAssertFalse(valid())
        entry["commissionLines"] = [["itemId": "sku", "rateBps": 303]]
        entry["profileId"] = ""
        XCTAssertFalse(valid())
        XCTAssertNil(PartnerLedgerContract.amount(true))
        XCTAssertNil(PartnerLedgerContract.amount(Double.infinity))
    }

    func testCommissionPercentIsExactInArabicAndEnglish() {
        for bps in 0...10_000 {
            XCTAssertEqual(PartnerCommissionTerms.bps(PartnerCommissionTerms.percent(bps)), bps)
        }
        XCTAssertEqual(PartnerCommissionTerms.bps(" ١٢٫٣٥ "), 1235)
        XCTAssertEqual(PartnerCommissionTerms.bps("۰٫۰۱"), 1)
        XCTAssertEqual(PartnerCommissionTerms.bps("1,25"), 125)
        XCTAssertEqual(PartnerCommissionTerms.bps("٠"), 0)
        for bad in ["", "12.345", "100.01", "-1", "nan", "1e2", "0%", "0.", "١٫٢.٠", "1,000", "1 2", "0000"] {
            XCTAssertNil(PartnerCommissionTerms.bps(bad), bad)
        }
    }

    func testCommissionRejectsMalformedOrAmbiguousRules() {
        var raw: [String: Any] = ["version": 0, "defaultBps": NSNull(), "products": ["p": 0], "services": [:] as [String: Int]]
        XCTAssertNotNil(PartnerCommissionTerms.decode(raw))
        raw["defaultBps"] = true
        XCTAssertNil(PartnerCommissionTerms.decode(raw))
        raw["defaultBps"] = 10_001
        XCTAssertNil(PartnerCommissionTerms.decode(raw))
        raw["defaultBps"] = nil
        XCTAssertNil(PartnerCommissionTerms.decode(raw))
        raw["defaultBps"] = 0
        raw["products"] = ["p": 2.1]
        XCTAssertNil(PartnerCommissionTerms.decode(raw))
        for id in ["", " slash", "..", "a/b", "__proto__", "__reserved__", "constructor", "prototype", "x\\ny"] {
            XCTAssertFalse(PartnerCommissionTerms.validID(id))
        }
        let row = PartnerCommissionLine(key: "item", rate: "1.25")
        XCTAssertNil(PartnerCommissionLine.values([row, row]))
        let rows = (0...50).map { PartnerCommissionLine(key: String($0), rate: "1") }
        XCTAssertNil(PartnerCommissionLine.values(rows))
        XCTAssertEqual(PartnerCommissionLine.values(Array(rows.prefix(50)))?.count, 50)
    }

    func testCommissionRequiresExactVersionAndExplicitInheritance() {
        let terms = PartnerCommissionTerms(version: 7, defaultBps: nil, products: ["p": 0], services: [:])
        let command = terms.command(profile: "acct_marketplace", reason: "Contract", commandID: "command1")
        XCTAssertTrue(command["defaultBps"] is NSNull)
        XCTAssertEqual(command["expectedVersion"] as? Int, 7)
        XCTAssertEqual(command["profileId"] as? String, "acct_marketplace")
        XCTAssertFalse(terms.confirms(terms))
        XCTAssertFalse(terms.confirms(.init(version: 8, defaultBps: 0, products: ["p": 0], services: [:])))
        XCTAssertFalse(terms.confirms(.init(version: 8, defaultBps: nil, products: [:], services: [:])))
        XCTAssertTrue(terms.confirms(.init(version: 8, defaultBps: nil, products: ["p": 0], services: [:])))
    }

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
        XCTAssertTrue(legacy.commissionRate.isNaN)
        XCTAssertTrue(legacy.costValue.isNaN)
        for invalid: Any in [true, "0", -1, 101] {
            let plan = PPProviderPlan(dictionary: ["platformCommissionRate": invalid], documentID: "bad")
            XCTAssertTrue(plan.commissionRate.isNaN)
        }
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

    func testReceiptMatchesQuotedFixedTermAndNoOtherAction() {
        let quote: [String: Any] = ["costType": "price", "currency": "KWD", "priceAmount": 12.345]
        for action in ["create", "change_plan", "renew"] {
            XCTAssertEqual(PartnerTermPayment.due(action: action, plan: quote), Decimal(string: "12.345"))
            XCTAssertEqual(PartnerTermPayment.due(action: action, plan: ["costType": "percentage"]), .zero)
            XCTAssertEqual(PartnerTermPayment.due(action: action, plan: ["costType": "price", "currency": "QAR", "priceAmount": 0]), .zero)
            XCTAssertNil(PartnerTermPayment.due(action: action, plan: ["costType": "price", "priceAmount": 12]))
            XCTAssertNil(PartnerTermPayment.due(action: action, plan: ["costType": "price", "currency": "QAR", "priceAmount": true]))
            XCTAssertNil(PartnerTermPayment.due(action: action, plan: ["costType": "price", "currency": "QAR", "priceAmount": -1]))
        }
        for action in ["pause", "cancel", "reject_request", "resume"] {
            XCTAssertEqual(PartnerTermPayment.due(action: action, plan: quote), .zero)
        }
    }

    func testPlanControlsUseKnownKeysAndExplicitLimits() {
        XCTAssertEqual(PartnerPlanControl.allCases.map(\.rawValue), ["branches", "products", "publishing", "services"])
        for key in PartnerPlanControl.allCases {
            var row = key.draft()
            XCTAssertTrue(row.valid)
            XCTAssertEqual(row.payload(at: 0)["limitValue"] as? String, "")
            row.limit = "١٠٠٠٠"
            XCTAssertEqual(row.payload(at: 0)["limitValue"] as? String, key.allowsLimit ? "10000" : "")
            row.enabled = false
            XCTAssertEqual(row.payload(at: 0)["limitValue"] as? String, "")
            XCTAssertEqual(row.payload(at: 0)["enabled"] as? Bool, false)
        }
        XCTAssertEqual(PartnerPlanControl.quota(" ۳ "), "3")
        for raw in ["10001", "0", "٠", "1.4", "1,000", "1e2", "-1", "١٥٫٣"] {
            XCTAssertNil(PartnerPlanControl.quota(raw))
        }
        var custom = PlanFeatureDraft(["featureKey": "bookings", "title": ["en": "Bookings", "ar": "الحجوزات"]])
        custom.key = " Branches "
        XCTAssertFalse(custom.valid)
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
