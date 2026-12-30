// Campaign Studio • offline, deterministic lifecycle and serialization checks
import XCTest
@testable import PurePetsAdmin

final class AdminCampaignTests: XCTestCase {
    private func example() -> BannerCampaign {
        var card = BannerCampaign()
        card.id = "campaign_test123"
        card.assetID = "asset_test1234"
        card.english = false
        card.ar.title = "اكتشف المزيد"
        card.ar.cta = "عرض"
        card.ar.accessibility = "عرض تفاصيل الإعلان"
        card.ar.alt = "صورة الإعلان"
        card.en.title = "Partial translation"
        card.action.kind = .ad
        card.action.target = "ad_123"
        card.editor = "author"
        return card
    }

    func testScheduleIsInclusiveAtStartExclusiveAtEndAndArchiveIsTerminal() {
        var card = example()
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        let end = start.addingTimeInterval(120)
        card.starts = start
        card.ends = end
        card.status = .scheduled
        XCTAssertEqual(card.phase(at: start.addingTimeInterval(-1)), .scheduled)
        XCTAssertEqual(card.phase(at: start), .live)
        XCTAssertEqual(card.phase(at: end), .expired)
        card.status = .paused
        XCTAssertEqual(card.phase(at: start), .paused)
        card.status = .archived
        XCTAssertEqual(card.phase(at: end), .archived)
        XCTAssertFalse(card.editable)
        card.status = .scheduled
        card.starts = .distantPast
        XCTAssertFalse(card.editable)
    }

    func testPublicationRequiresAnAttributedDraftAndAnotherPublisher() {
        var card = example()
        var rights = CampaignAccess(uid: "author", view: true, publish: true)
        XCTAssertFalse(rights.mayPublish(card))
        rights.uid = "reviewer"
        XCTAssertTrue(rights.mayPublish(card))
        card.status = .live
        XCTAssertFalse(rights.mayPublish(card))
        card.status = .paused
        XCTAssertTrue(rights.mayPublish(card))
        card.editor = ""
        XCTAssertFalse(rights.mayPublish(card))
        card.editor = "author"
        card.ends = .distantPast
        XCTAssertFalse(rights.mayPublish(card))
        card.ends = nil
        rights.publish = false
        XCTAssertFalse(rights.mayPublish(card))
    }

    func testRoundTripPreservesDatesAudienceAndOnlyAuthoredFields() throws {
        var card = example()
        card.pets = "5، 12"
        card.cities = "Alexandria, Cairo"
        card.starts = Date(timeIntervalSince1970: 2_000_000_000.5)
        card.ends = card.starts?.addingTimeInterval(3600)
        card.fallback = BannerAction()
        var raw = card.payload
        XCTAssertNil(raw["draftEditedBy"])
        XCTAssertNil(raw["status"])
        XCTAssertEqual(raw.bcMap("targeting").bcStrings("locales"), ["ar"])
        XCTAssertEqual(raw.bcMap("targeting").bcStrings("petTypes"), ["5", "12"])
        raw["status"] = "draft"
        raw["revision"] = 8
        raw["draftEditedBy"] = "editor"
        raw["updatedBy"] = "publisher"
        let roundtrip = try XCTUnwrap(BannerCampaign(raw))
        XCTAssertEqual(roundtrip.revision, 8)
        XCTAssertEqual(roundtrip.editor, "editor")
        XCTAssertEqual(roundtrip.starts, card.starts)
        XCTAssertEqual(roundtrip.ends, card.ends)
        XCTAssertEqual(roundtrip.en.title, card.en.title)
        XCTAssertEqual(roundtrip.fallback?.screen, "marketplace")
        card.fallback = nil
        XCTAssertNil(card.payload.bcMap("action")["fallback"])
        raw["status"] = "unrecognized"
        XCTAssertNil(BannerCampaign(raw))
    }

    func testEveryDestinationHasAValidWireRepresentationAndRejectsUnsafeValues() {
        XCTAssertEqual(BannerDestination.allCases.count, 10)
        for kind in BannerDestination.allCases {
            var item = BannerAction()
            item.kind = kind
            item.target = "target_123"
            item.phone = "+201234567890"
            item.template = "campaign.hello"
            item.url = "https://example.org/banner"
            item.backupURL = "https://example.org/help"
            XCTAssertTrue(item.isValid, kind.rawValue)
            let result = BannerAction(item.payload)
            XCTAssertEqual(result.kind, kind)
            XCTAssertTrue(result.isValid, kind.rawValue)
            XCTAssertNil(item.payload["fallback"])
        }
        var item = BannerAction()
        item.kind = .category
        item.target = "5"
        XCTAssertTrue(item.isValid)
        item.kind = .product
        XCTAssertFalse(item.isValid)
        item.kind = .web
        item.url = "https://user:pass@example.org"
        XCTAssertFalse(item.isValid)
        item.url = "http://example.org"
        XCTAssertFalse(item.isValid)
        item.kind = .screen
        item.screen = "private"
        XCTAssertFalse(item.isValid)
    }

    func testDuplicatingAnExpiredBannerDropsLineageAndWindowWithoutMutatingSource() {
        var card = example()
        card.status = .archived
        card.revision = 7
        card.starts = Date(timeIntervalSince1970: 1)
        card.ends = Date(timeIntervalSince1970: 2)
        let copy = card.duplicate(position: 9)
        XCTAssertNotEqual(copy.id, card.id)
        XCTAssertEqual(copy.status, .draft)
        XCTAssertEqual(copy.position, 9)
        XCTAssertEqual(copy.revision, 0)
        XCTAssertTrue(copy.editor.isEmpty)
        XCTAssertNil(copy.starts)
        XCTAssertNil(copy.ends)
        XCTAssertEqual(copy.assetID, card.assetID)
        XCTAssertEqual(card.status, .archived)
        XCTAssertEqual(card.revision, 7)
    }

    func testLocaleAndSettingsValidationPreservesPartialTranslations() {
        var card = example()
        card.minVersion = "2.0.0-beta"
        card.maxVersion = "2"
        XCTAssertNil(card.issue(hasPhoto: false))
        card.english = true
        XCTAssertNotNil(card.issue(hasPhoto: false))
        var config = BannerSettings()
        config.revision = 6
        config.templates = [CampaignTemplate(key: "welcome", text: "Hello")]
        XCTAssertTrue(config.valid)
        config.templates.append(CampaignTemplate(key: "welcome", text: "أهلاً"))
        XCTAssertFalse(config.valid)
        config.templates.removeAll()
        XCTAssertTrue(config.payload.bcMap("whatsappMessageTemplates").isEmpty)
        XCTAssertEqual(config.payload.bcInt("expectedRevision"), 6)
    }
}
