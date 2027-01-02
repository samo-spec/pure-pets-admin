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

    func testHomePreviewRejectsAnOldLibraryAndMismatchedResponses() throws {
        let row: BannerDocument = ["id": "campaign_001", "title": "عرض",
            "imageUrl": "https://example.org/banner.png", "alt": "صورة", "endsAt": "2030-04-02T10:00:00Z"]
        var response: BannerDocument = ["homePreviewVersion": 1, "locale": "ar", "homePlacement": "hidden",
            "eligibleCount": 1, "visibleCount": 0, "items": [row], "exclusions": [String]()]
        let preview = try HomeCampaignPreview(response, arabic: true)
        XCTAssertEqual(preview.items.first?.copy.alt, "صورة")
        XCTAssertEqual(preview.revalidateAt, row.bcDate("endsAt"))
        XCTAssertThrowsError(try HomeCampaignPreview(["cards": []], arabic: true))
        XCTAssertThrowsError(try HomeCampaignPreview(response, arabic: false))
        response["visibleCount"] = 1
        XCTAssertThrowsError(try HomeCampaignPreview(response, arabic: true))
        response["homePlacement"] = "visible"
        XCTAssertNoThrow(try HomeCampaignPreview(response, arabic: true))
        response["items"] = [row, row]
        response["eligibleCount"] = 2
        response["visibleCount"] = 2
        XCTAssertThrowsError(try HomeCampaignPreview(response, arabic: true))
    }

    func testVisibleButEmptyIsDifferentFromAReadFailure() throws {
        var response: BannerDocument = ["homePreviewVersion": 1, "locale": "en", "homePlacement": "visible",
            "eligibleCount": 0, "visibleCount": 0, "items": [BannerDocument](), "exclusions": [String]()]
        XCTAssertTrue(try HomeCampaignPreview(response, arabic: false).items.isEmpty)
        response["exclusions"] = ["scheduled", "expired", "media", "route"]
        XCTAssertEqual(try HomeCampaignPreview(response, arabic: false).exclusions.count, 4)
        response["exclusions"] = ["internal-only"]
        XCTAssertThrowsError(try HomeCampaignPreview(response, arabic: false))
        response.removeValue(forKey: "exclusions")
        XCTAssertThrowsError(try HomeCampaignPreview(response, arabic: false))
    }

    func testLegacyPhoneAndMissingMediaNeverBecomeAnApprovedCampaign() {
        let source: BannerDocument = ["ChildsPannerID": "legacy", "pannerOnTapAction": 3,
            "pannerOnTapValue": "+1234567890", "titleTextAr": "عرض", "titleTextEn": "Offer",
            "status": "live", "editor": "staff", "assetID": "old", "endsAt": "2030-01-01T12:00:00Z"]
        let item = CampaignImportCandidate(source, groupID: "HOME_MAIN_TOP_CAROUSEL", position: 4)
        XCTAssertFalse(item.hasSourceArtwork)
        XCTAssertEqual(item.draft.ar.title, "عرض")
        XCTAssertEqual(item.draft.en.title, "Offer")
        XCTAssertEqual(item.draft.position, 4)
        XCTAssertEqual(item.draft.status, .draft)
        XCTAssertEqual(item.draft.revision, 0)
        XCTAssertNotEqual(item.draft.id, item.sourceID)
        XCTAssertTrue(item.draft.assetID.isEmpty && item.draft.editor.isEmpty)
        XCTAssertNil(item.draft.imageURL)
        XCTAssertNil(item.draft.ends)
        XCTAssertEqual(item.draft.firstIssue(hasPhoto: false), .artwork)
        XCTAssertTrue(item.draft.action.phone.isEmpty)
        XCTAssertFalse(item.draft.action.isValid)
    }

    func testLegacyCopyPreservesValidDestinationsAndRequiresFreshMedia() {
        var source: BannerDocument = ["pannerOnTapValue": "product_123", "pannerOnTapAction": 0,
                                      "backgroundImageURL": "https://example.org/old.png"]
        let item = CampaignImportCandidate(source, groupID: "home", position: 1)
        XCTAssertTrue(item.hasSourceArtwork)
        XCTAssertNil(item.draft.imageURL)
        XCTAssertEqual(item.draft.action.kind, .accessory)
        XCTAssertEqual(item.draft.action.target, "product_123")
        XCTAssertTrue(item.draft.action.isValid)
        let invalidCodes: [Any] = [false, 1.5, 3, 99, "0", NSNull()]
        for code in invalidCodes {
            source["pannerOnTapAction"] = code
            XCTAssertFalse(CampaignImportCandidate(source, groupID: "home", position: 1).draft.action.isValid)
        }
        source.removeValue(forKey: "pannerOnTapAction")
        XCTAssertFalse(CampaignImportCandidate(source, groupID: "home", position: 1).draft.action.isValid)
    }

    func testPlacementSampleValidatesAudienceAndDoesNotAddressCustomers() throws {
        var sample = CampaignAudienceSample()
        XCTAssertFalse(sample.valid)
        sample.appVersion = "3.4.1"
        sample.city = "123"
        XCTAssertTrue(sample.valid)
        XCTAssertEqual(sample.payload(arabic: true).bcString("locale"), "ar")
        XCTAssertNil(sample.payload(arabic: false)["uid"])
        sample.appVersion = "3.4."
        XCTAssertFalse(sample.valid)
        XCTAssertThrowsError(try CampaignAudienceSample.explanation([:]))
        XCTAssertThrowsError(try CampaignAudienceSample.explanation(
            ["placement": ["reason": "shown", "position": 3, "count": 2] as BannerDocument]))
        XCTAssertEqual(try CampaignAudienceSample.explanation(["placement": ["reason": "language"]]), bc("sample_language"))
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

    func testReviewIsBoundToTheSavedCardAndChecksEffectiveDelivery() throws {
        var card = example()
        card.revision = 7
        card.fallback = BannerAction()
        var result: BannerDocument = ["campaignId": card.id, "revision": 7, "mediaReady": true,
            "destinationReady": true, "usedFallback": true, "fallbackReady": true, "settingsRevision": 4,
            "surfaceEnabled": true, "locales": ["ar"]]
        let ready = try CampaignDelivery(result, for: card)
        XCTAssertTrue(ready.canDeliver)
        XCTAssertTrue(ready.usedFallback)
        XCTAssertEqual(ready.settingsRevision, 4)
        for key in ["mediaReady", "surfaceEnabled"] {
            result[key] = false
            XCTAssertFalse(try CampaignDelivery(result, for: card).canDeliver)
            result[key] = true
        }
        result["locales"] = [String]()
        XCTAssertFalse(try CampaignDelivery(result, for: card).canDeliver)
        result["revision"] = 6
        XCTAssertThrowsError(try CampaignDelivery(result, for: card))
        result["revision"] = 7
        result["campaignId"] = "different"
        XCTAssertThrowsError(try CampaignDelivery(result, for: card))
    }

    func testSpokenCopyIncludesImageAndDeduplicatesTheAction() {
        var copy = example().ar
        XCTAssertEqual(copy.spokenSummary, "عرض تفاصيل الإعلان. صورة الإعلان. عرض")
        copy.accessibility = "  عرض "
        XCTAssertEqual(copy.spokenSummary, "عرض. صورة الإعلان")
        copy.accessibility = ""
        copy.subtitle = copy.title
        XCTAssertEqual(copy.spokenSummary, "اكتشف المزيد. صورة الإعلان. عرض")
    }

    func testVersionAndWhatsAppBoundariesMatchTheService() {
        var card = example()
        card.minVersion = "2.10"
        card.maxVersion = "2.9"
        XCTAssertEqual(card.firstIssue(hasPhoto: false), .versions)
        var settings = BannerSettings()
        card.action.kind = .whatsapp
        card.action.phone = "+201234567890"
        for size in [80, 81] {
            card.action.template = String(repeating: "x", count: size)
            settings.templates = [CampaignTemplate(key: card.action.template, text: "Hello")]
            XCTAssertEqual(card.action.isValid, size == 80)
            XCTAssertEqual(settings.valid, size == 80)
        }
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
