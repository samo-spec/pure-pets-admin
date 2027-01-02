//
//  PurePetsAdminTests.m
//  PurePetsAdminTests
//
//  Created by Mohammed Ahmed on 20/08/2025.
//

#import <XCTest/XCTest.h>
#import "PPPaymentManagementModels.h"
#import "PPFulfillmentService.h"
#import "PPStaffAuth.h"
#import "PetAccessory.h"
#import "PPPOSService.h"
#import "PPBranchModel.h"
#import "PPBranchContextManager.h"

@interface PurePetsAdminTests : XCTestCase

@end

@implementation PurePetsAdminTests

- (void)testBannerEntryAndEditorUseTheSameGlobalAuthority {
    NSArray *grants = @[kStaffPermCampaignsView, kStaffPermCampaignsEdit];
    PPStaffDoc *(^staff)(NSString *, NSArray *, NSArray *, BOOL) =
        ^PPStaffDoc *(NSString *mode, NSArray *legacy, NSArray *projected, BOOL global) {
        NSMutableDictionary *fields = [@{@"status": @"active", @"role": @"custom_campaigns",
            @"permissions": [@[kStaffPermDashboardView] arrayByAddingObjectsFromArray:legacy],
            @"scope": @{@"global": @(global)}, @"authorization": @{@"globalPermissions": projected}} mutableCopy];
        if (mode) fields[@"authorizationMode"] = mode;
        return [[PPStaffDoc alloc] initWithDictionary:fields uid:@"editor"];
    };
    PPStaffDoc *editor = staff(@"enforced", @[], grants, NO);
    XCTAssertTrue(editor.canOpenBannerWorkspace);
    XCTAssertTrue([editor hasGlobalCampaignPermission:kStaffPermCampaignsEdit]);
    XCTAssertFalse([editor hasPermission:kStaffPermCampaignsEdit]);
    XCTAssertFalse(editor.canManageBannerGroups);
    XCTAssertFalse(staff(@"enforced", grants, @[], YES).canOpenBannerWorkspace);
    XCTAssertTrue(staff(nil, grants, @[], YES).canOpenBannerWorkspace);
    XCTAssertTrue(staff(@"shadow", grants, @[], YES).canOpenBannerWorkspace);
    XCTAssertFalse(staff(@"prepared", grants, @[], NO).canOpenBannerWorkspace);
    XCTAssertFalse(staff(@"legacy", @[], grants, YES).canOpenBannerWorkspace);
    XCTAssertFalse(staff(@"retired", grants, grants, YES).canOpenBannerWorkspace);
    PPStaffDoc *groups = staff(nil, @[kStaffPermBannersManage], @[], YES);
    XCTAssertTrue(groups.canOpenBannerWorkspace);
    XCTAssertFalse([groups hasGlobalCampaignPermission:kStaffPermCampaignsEdit]);
}

- (void)testRecoveryRequiresPreexistingDriverAndCustodyEvidence {
    NSMutableDictionary *child = [@{@"status": @"delivery_assigned", @"deliveryUserId": @"driver",
                                   @"deliveryAssignedAt": NSDate.date} mutableCopy];
    PPFulfillmentRecord *(^snapshot)(void) = ^{
        return [[PPFulfillmentRecord alloc] initWithDictionary:child documentID:@"child"];
    };
    XCTAssertFalse([snapshot().recoveryTargets containsObject:@"awaiting_handover"]);
    XCTAssertTrue([snapshot().recoveryTargets containsObject:@"cancelled"]);
    child[@"awaitingHandoverAt"] = NSDate.date;
    XCTAssertTrue([snapshot().recoveryTargets containsObject:@"awaiting_handover"]);
    child[@"status"] = @"awaiting_handover";
    XCTAssertFalse([snapshot().recoveryTargets containsObject:@"handed_over"]);
    child[@"handedOverAt"] = NSDate.date;
    XCTAssertTrue([snapshot().recoveryTargets containsObject:@"handed_over"]);
    child[@"status"] = @"handed_over";
    XCTAssertFalse([snapshot().recoveryTargets containsObject:@"in_transit"]);
    child[@"inTransitAt"] = NSDate.date;
    XCTAssertTrue([snapshot().recoveryTargets containsObject:@"in_transit"]);
    [child removeObjectForKey:@"deliveryUserId"];
    XCTAssertFalse([snapshot().recoveryTargets containsObject:@"in_transit"]);
}

- (void)testReviewedMixedOrderRetainsItsBoundRefundUntilSettlement {
    NSMutableDictionary *data = [@{
        @"status": @"paid", @"totalAmount": @71, @"fulfillmentVersion": @1,
        @"fulfillmentOrderIDs": @[@"store", @"partner"], @"refundStatus": @"pending",
        @"items": @[@{@"ownerType": @"partner"}],
        @"itemReview": @{@"fulfillmentID": @"store", @"originalTotal": @71,
                         @"revisedTotal": @39, @"refundDue": @32},
        @"refundReservedAmount": @32
    } mutableCopy];
    PPPaymentManagementFilters *pending = [PPPaymentManagementFilters defaultFilters];
    pending.statusKey = @"refund_due";
    PPPaymentAdminRecord *record = [PPPaymentAdminRecord recordFromDictionary:data documentID:@"mixed"];
    XCTAssertEqualObjects(record.reviewedTotal, @39);
    XCTAssertEqualObjects(record.reviewCapturedAmount, @71);
    XCTAssertEqual(record.reviewRefundRemaining, 32);
    XCTAssertTrue([record matchesFilters:pending]);
    data[@"refundReservedAmount"] = @0;
    data[@"refundSettledAmount"] = @12;
    data[@"refundStatus"] = @"partially_refunded";
    record = [PPPaymentAdminRecord recordFromDictionary:data documentID:@"mixed"];
    XCTAssertEqual(record.reviewRefundRemaining, 20);
    data[@"refundSettledAmount"] = @32;
    record = [PPPaymentAdminRecord recordFromDictionary:data documentID:@"mixed"];
    XCTAssertFalse([record matchesFilters:pending]);
    XCTAssertEqual(record.reviewRefundRemaining, 0);
    XCTAssertTrue([record matchesFilters:[PPPaymentManagementFilters defaultFilters]]);
    data[@"fulfillmentOrderIDs"] = @[@"partner"];
    record = [PPPaymentAdminRecord recordFromDictionary:data documentID:@"unrelated"];
    XCTAssertNil(record.reviewCapturedAmount);
    XCTAssertFalse([record matchesFilters:[PPPaymentManagementFilters defaultFilters]]);
}

- (void)testReviewKeepsZeroTotalWithoutInferringCashCapture {
    PPPaymentAdminRecord *record = [PPPaymentAdminRecord recordFromDictionary:@{
        @"fulfillmentVersion": @1, @"fulfillmentOrderIDs": @[@"store"],
        @"itemReview": @{@"fulfillmentID": @"store", @"originalTotal": @71,
                         @"revisedTotal": @0, @"refundDue": @0}
    } documentID:@"cash"];
    XCTAssertEqualObjects(record.reviewedTotal, @0);
    XCTAssertNil(record.reviewCapturedAmount);
}

- (void)testPartialAndIncompleteParcelSummariesDoNotCloseTheWholeOrder {
    NSMutableDictionary *data = [@{@"status": @"delivered", @"fulfillmentVersion": @1,
        @"fulfillmentOrderIDs": @[@"a", @"b"],
        @"fulfillmentSummary": @{@"total": @2, @"byStatus": @{@"delivered": @1, @"preparing": @1}}
    } mutableCopy];
    PPPaymentAdminRecord *record = [PPPaymentAdminRecord recordFromDictionary:data documentID:@"split"];
    XCTAssertEqual(record.deliveredParcelCount, 1);
    XCTAssertNotEqualObjects(record.workflowStatusKey, @"delivered");
    [data removeObjectForKey:@"fulfillmentSummary"];
    record = [PPPaymentAdminRecord recordFromDictionary:data documentID:@"split"];
    XCTAssertEqual(record.deliveredParcelCount, -1);
    XCTAssertNotEqualObjects(record.workflowStatusKey, @"delivered");
    data[@"fulfillmentSummary"] = @{@"total": @2, @"byStatus": @{@"payment_pending": @1, @"completed": @1}};
    record = [PPPaymentAdminRecord recordFromDictionary:data documentID:@"split"];
    XCTAssertEqual(record.deliveredParcelCount, 2);
}

- (void)testInventoryModelRejectsNullAndMalformedScalarsWithoutCrashing {
    NSArray *invalidValues = @[NSNull.null, @[], @{}, @(NAN), @(INFINITY)];
    NSArray *keys = @[@"quantity", @"reservedQuantity", @"revision", @"inventorySchemaVersion",
        @"petMainCategoryID", @"petSubCategoryID", @"cityID", @"accessKindType", @"type",
        @"condition", @"hasCommerceConfig", @"isAllCategories", @"isAllSubCategories",
        @"isArchived", @"isLivePet", @"isNew", @"hasOffer", @"showInAppMarket",
        @"isBlocked", @"isDeleted", @"is_deleted", @"deleted", @"isDisabled", @"active", @"noStock"];
    for (id invalid in invalidValues) {
        NSMutableDictionary *payload = [NSMutableDictionary dictionary];
        for (NSString *key in keys) payload[key] = invalid;
        PetAccessory *item = [[PetAccessory alloc] initWithDictionary:payload documentID:@"malformed"];
        XCTAssertEqual(item.quantity, 0);
        XCTAssertEqual(item.reservedQuantity, 0);
        XCTAssertFalse(item.active);
        XCTAssertEqualObjects(item.accessoryID, @"malformed");
    }
}

- (void)testInventoryModelPreservesLegacyNumericStringsAndFiltersInvalidCategories {
    PetAccessory *item = [[PetAccessory alloc] initWithDictionary:@{
        @"quantity": @"12", @"reservedQuantity": @"2", @"price": @"9.50", @"type": @"2",
        @"petMainCategoryIDs": @[@"3", @3, NSNull.null, @{}, @1.5],
        @"imageURLsArray": @[@"https://example.invalid/item.jpg"],
        @"imageMeta": @[@{@"width": NSNull.null, @"height": @{}}]
    } documentID:@"legacy"];
    XCTAssertEqual(item.quantity, 12);
    XCTAssertEqual(item.reservedQuantity, 2);
    XCTAssertEqualWithAccuracy(item.price.doubleValue, 9.5, 0.001);
    XCTAssertEqualObjects(item.petMainCategoryIDs, (@[@3]));
    XCTAssertNoThrow([item imageItems]);
}

- (void)setUp {
    // Put setup code here. This method is called before the invocation of each test method in the class.
}

- (void)tearDown {
    // Put teardown code here. This method is called after the invocation of each test method in the class.
}

- (void)testExample {
    PPPaymentAdminRecord *record = [PPPaymentAdminRecord recordFromDictionary:@{
        @"orderId": @"order_1",
        @"status": @"paid",
        @"refundStatus": @"",
        @"totalAmount": @100,
        @"currency": @"QAR"
    } documentID:@"order_1"];

    XCTAssertEqualObjects([record workflowStatusKey], @"paid");
}

- (void)testWorkflowStatusPrefersRefundSignals {
    PPPaymentAdminRecord *record = [PPPaymentAdminRecord recordFromDictionary:@{
        @"orderId": @"order_2",
        @"status": @"paid",
        @"totalAmount": @120,
        @"currency": @"QAR"
    } documentID:@"order_2"];

    PPPaymentAdminSupportRequest *refundRequest = [PPPaymentAdminSupportRequest requestFromDictionary:@{
        @"requestId": @"req_1",
        @"type": @"refund",
        @"status": @"refunded",
        @"finalResolution": @"refunded"
    } documentID:@"req_1"];

    [record applyRequestSummaries:@[refundRequest]];
    XCTAssertEqualObjects([record workflowStatusKey], @"refunded");
}

- (void)testCanApproveOnlyPendingOrders {
    XCTAssertTrue([PPPaymentAdminRecord canApproveOrderStatus:@"pending"]);
    XCTAssertTrue([PPPaymentAdminRecord canApproveOrderStatus:@"verification_pending"]);
    XCTAssertFalse([PPPaymentAdminRecord canApproveOrderStatus:@"paid"]);
    XCTAssertFalse([PPPaymentAdminRecord canApproveOrderStatus:@"cancelled"]);
}

- (void)testRefundResolutionRequiresRefundRequestType {
    PPPaymentAdminRecord *order = [PPPaymentAdminRecord recordFromDictionary:@{
        @"orderId": @"order_3",
        @"status": @"paid",
        @"transactionId": @"txn_1",
        @"paidAt": [NSDate date],
        @"totalAmount": @200
    } documentID:@"order_3"];

    PPPaymentAdminSupportRequest *complaintRequest = [PPPaymentAdminSupportRequest requestFromDictionary:@{
        @"requestId": @"req_2",
        @"type": @"complaint",
        @"status": @"approved"
    } documentID:@"req_2"];

    XCTAssertFalse([PPPaymentAdminRecord canResolveRequest:complaintRequest
                                                withAction:PPPaymentAdminRequestResolutionRefund
                                                    order:order]);
    XCTAssertFalse([PPPaymentAdminRecord canResolveRequest:complaintRequest
                                                withAction:PPPaymentAdminRequestResolutionPartialRefund
                                                    order:order]);
}

- (void)testCompleteResolutionAllowsReturnRequestsOnlyAfterApproval {
    PPPaymentAdminRecord *order = [PPPaymentAdminRecord recordFromDictionary:@{
        @"orderId": @"order_4",
        @"status": @"paid",
        @"transactionId": @"txn_4",
        @"paidAt": [NSDate date],
        @"totalAmount": @90
    } documentID:@"order_4"];

    PPPaymentAdminSupportRequest *returnPending = [PPPaymentAdminSupportRequest requestFromDictionary:@{
        @"requestId": @"req_3",
        @"type": @"return",
        @"status": @"pending_review"
    } documentID:@"req_3"];
    PPPaymentAdminSupportRequest *returnApproved = [PPPaymentAdminSupportRequest requestFromDictionary:@{
        @"requestId": @"req_4",
        @"type": @"return",
        @"status": @"approved"
    } documentID:@"req_4"];
    PPPaymentAdminSupportRequest *refundApproved = [PPPaymentAdminSupportRequest requestFromDictionary:@{
        @"requestId": @"req_5",
        @"type": @"refund",
        @"status": @"approved"
    } documentID:@"req_5"];

    XCTAssertFalse([PPPaymentAdminRecord canResolveRequest:returnPending
                                                withAction:PPPaymentAdminRequestResolutionComplete
                                                    order:order]);
    XCTAssertTrue([PPPaymentAdminRecord canResolveRequest:returnApproved
                                               withAction:PPPaymentAdminRequestResolutionComplete
                                                   order:order]);
    XCTAssertFalse([PPPaymentAdminRecord canResolveRequest:refundApproved
                                                withAction:PPPaymentAdminRequestResolutionComplete
                                                    order:order]);
}

- (void)testRoleOnlyCanonicalStaffRecordUsesInfraDefaults {
    PPStaffDoc *staff = [[PPStaffDoc alloc] initWithDictionary:@{
        @"status": @"active",
        @"role": @"payments_manager"
    } uid:@"staff_1"];

    XCTAssertTrue(staff.canAccessStaffWorkspace);
    XCTAssertTrue([staff hasPermission:kStaffPermPaymentsView]);
    XCTAssertTrue([staff hasPermission:kStaffPermPosHistory]);
    XCTAssertFalse([staff hasPermission:kStaffPermStockManage]);
}

- (void)testDisabledCanonicalStaffRecordCannotAuthorize {
    PPStaffDoc *staff = [[PPStaffDoc alloc] initWithDictionary:@{
        @"status": @"disabled",
        @"role": @"owner"
    } uid:@"staff_2"];

    XCTAssertFalse(staff.isActive);
    XCTAssertFalse(staff.canAccessStaffWorkspace);
    XCTAssertFalse([staff hasPermission:kStaffPermPaymentsView]);
}

- (void)testUnknownCanonicalRoleFallsBackToViewerWithoutDroppingExplicitPermission {
    PPStaffDoc *staff = [[PPStaffDoc alloc] initWithDictionary:@{
        @"status": @"active",
        @"role": @"custom_operations_label",
        @"permissions": @[kStaffPermDashboardView, kStaffPermSupportView]
    } uid:@"staff_3"];

    XCTAssertEqualObjects(staff.role, PPStaffRoleViewer);
    XCTAssertTrue([staff hasPermission:kStaffPermSupportView]);
    XCTAssertFalse([staff hasPermission:kStaffPermPaymentsManage]);
}

- (void)testLivePetWithNullProjectionPriceRemainsUnpricedWithoutCrashing {
    PetAccessory *livePet = [[PetAccessory alloc] initWithDictionary:@{
        @"name": @"Unpriced live pet",
        @"accessKindType": @(AccessTypeLivePet),
        @"inventoryMode": @"INDIVIDUAL_TRACKED",
        @"quantity": @1,
        @"price": [NSNull null],
        @"finalPrice": [NSNull null],
        @"sellPrice": [NSNull null],
        @"availableUnitPriceMin": [NSNull null]
    } documentID:@"live_pet_unpriced"];

    XCTAssertFalse(livePet.hasResolvedSellingPrice);
    XCTAssertEqualObjects(livePet.finalPrice, @(0));

    NSDictionary *payload = [livePet toFirestoreDictionary];
    XCTAssertNil(payload[@"price"]);
    XCTAssertNil(payload[@"finalPrice"]);
}

- (void)testLivePetUsesServerProjectedAvailableUnitMinimumPrice {
    PetAccessory *livePet = [[PetAccessory alloc] initWithDictionary:@{
        @"name": @"Priced live pet",
        @"accessKindType": @(AccessTypeLivePet),
        @"inventoryMode": @"INDIVIDUAL_TRACKED",
        @"quantity": @1,
        @"price": [NSNull null],
        @"finalPrice": [NSNull null],
        @"availableUnitPriceMin": @125.5
    } documentID:@"live_pet_priced"];

    XCTAssertTrue(livePet.hasResolvedSellingPrice);
    XCTAssertEqualWithAccuracy(livePet.price.doubleValue, 125.5, 0.001);
    XCTAssertEqualWithAccuracy(livePet.finalPrice.doubleValue, 125.5, 0.001);
}

- (void)testAccessoryFirestoreDictionaryDoesNotClaimServerInventoryFields {
    PetAccessory *acc = [[PetAccessory alloc] init];
    acc.name = @"عش طيور";
    acc.price = @200;
    acc.quantity = 10;
    acc.inventoryMode = @"INDIVIDUAL_TRACKED";
    acc.inventorySchemaVersion = 2;
    acc.reservedQuantity = 5;

    NSDictionary *payload = [acc toFirestoreDictionary];
    XCTAssertNotNil(payload[@"name"]);
    XCTAssertEqualObjects(payload[@"name"], @"عش طيور");
    XCTAssertNil(payload[@"inventoryMode"], @"Client writes must not claim inventoryMode (violates clientDoesNotClaimServerInventoryFields)");
    XCTAssertNil(payload[@"inventorySchemaVersion"], @"Client writes must not claim inventorySchemaVersion (violates clientDoesNotClaimServerInventoryFields)");
    XCTAssertNil(payload[@"reservedQuantity"], @"Client writes must not claim reservedQuantity");
    XCTAssertNil(payload[@"inventoryCreateCommandId"]);
    XCTAssertNil(payload[@"inventoryCreateFingerprint"]);
    XCTAssertNil(payload[@"inventoryMigratedAt"]);
    XCTAssertNil(payload[@"inventoryMigratedBy"]);
}

- (void)testPOSReceiptParsesCanonicalTransactionAndExactUnitDetails {
    PPPOSReceipt *receipt = [[PPPOSReceipt alloc] initWithDictionary:@{
        @"posSchemaVersion": @3,
        @"subtotal": @250,
        @"discount": @25,
        @"total": @225,
        @"cashReceived": @250,
        @"changeDue": @25,
        @"currency": @"QAR",
        @"paymentMethod": @"cash",
        @"status": @"completed",
        @"customerName": @"Receipt Customer",
        @"customerPhone": @"50000000",
        @"note": @"Handle with care",
        @"source": @"admin_ios",
        @"operator": @"staff_1",
        @"items": @[
            @{
                @"productId": @"live_pet_1",
                @"name": @"Tracked bird",
                @"unitPrice": @112.5,
                @"quantity": @2,
                @"lineTotal": @225,
                @"inventoryMode": @"INDIVIDUAL_TRACKED",
                @"unitIds": @[@"unit_1", @"unit_2"],
                @"unitRingTags": @[@"QA-101", @"QA-102"]
            }
        ]
    } documentID:@"txn_receipt_1"];

    XCTAssertEqualObjects(receipt.receiptID, @"txn_receipt_1");
    XCTAssertEqual(receipt.schemaVersion, 3);
    XCTAssertEqualWithAccuracy(receipt.subtotal, 250, 0.001);
    XCTAssertEqualWithAccuracy(receipt.discount, 25, 0.001);
    XCTAssertEqualWithAccuracy(receipt.total, 225, 0.001);
    XCTAssertEqualWithAccuracy(receipt.cashReceived, 250, 0.001);
    XCTAssertEqualWithAccuracy(receipt.changeDue, 25, 0.001);
    XCTAssertEqualObjects(receipt.status, @"completed");
    XCTAssertEqualObjects(receipt.customerName, @"Receipt Customer");
    XCTAssertEqualObjects(receipt.operatorID, @"staff_1");
    XCTAssertEqual(receipt.items.count, 1);
    XCTAssertEqualObjects(receipt.items.firstObject.unitRingTags, (@[@"QA-101", @"QA-102"]));
    XCTAssertEqualWithAccuracy(receipt.items.firstObject.lineTotal, 225, 0.001);
}

- (void)testBranchModelSerializationAndEnterpriseFields {
    NSDictionary *raw = @{
        @"code": @"PP-BRCH-DOHA0001",
        @"nameAr": @"فرع الدوحة",
        @"nameEn": @"Doha Branch",
        @"address": @"Al Sadd, Doha",
        @"city": @"Doha",
        @"zoneNumber": @"45",
        @"streetNumber": @"340",
        @"buildingNumber": @"18",
        @"phone": @"+974 4444 1111",
        @"whatsapp": @"+974 5555 1111",
        @"email": @"doha@purepets.qa",
        @"latitude": @(25.2605),
        @"longitude": @(51.4880),
        @"isActive": @YES,
        @"isDefault": @YES,
        @"isConsumerAppStock": @YES,
        @"isDeleted": @NO,
        @"stockMode": @"branch",
        @"capabilities": @{
            @"pos": @YES,
            @"pickup": @YES,
            @"hotel": @YES,
            @"vet": @NO
        },
        @"managerId": @"staff_manager_99",
        @"managerName": @"Sara Manager",
        @"operatingHours": @"08:00 - 22:00",
        @"taxNumber": @"QA-974000123",
        @"crNumber": @"CR-104928",
        @"schemaVersion": @(2),
        @"revision": @(4),
        @"updatedBy": @"staff_owner_01"
    };

    PPBranchModel *model = [PPBranchModel fromDictionary:raw withID:@"branch_doha_01"];
    XCTAssertEqualObjects(model.branchID, @"branch_doha_01");
    XCTAssertEqualObjects(model.code, @"PP-BRCH-DOHA0001");
    XCTAssertEqualObjects(model.nameAr, @"فرع الدوحة");
    XCTAssertEqualObjects(model.nameEn, @"Doha Branch");
    XCTAssertEqualObjects(model.city, @"Doha");
    XCTAssertEqualObjects(model.zoneNumber, @"45");
    XCTAssertEqualObjects(model.streetNumber, @"340");
    XCTAssertEqualObjects(model.buildingNumber, @"18");
    XCTAssertEqualObjects(model.whatsapp, @"+974 5555 1111");
    XCTAssertEqualObjects(model.email, @"doha@purepets.qa");
    XCTAssertTrue(model.hasCoordinates);
    XCTAssertTrue(model.isActive);
    XCTAssertTrue(model.isDefault);
    XCTAssertTrue(model.isConsumerAppStock);
    XCTAssertFalse(model.isDeleted);
    XCTAssertEqual(model.stockMode, PPBranchStockModeBranch);
    XCTAssertTrue([model hasCapability:PPBranchCapabilityHotel]);
    XCTAssertFalse([model hasCapability:PPBranchCapabilityVet]);
    XCTAssertEqualObjects(model.managerId, @"staff_manager_99");
    XCTAssertEqualObjects(model.managerName, @"Sara Manager");
    XCTAssertEqualObjects(model.operatingHours, @"08:00 - 22:00");
    XCTAssertEqualObjects(model.taxNumber, @"QA-974000123");
    XCTAssertEqualObjects(model.crNumber, @"CR-104928");
    XCTAssertEqual(model.schemaVersion, 2);
    XCTAssertEqual(model.revision, 4);
    XCTAssertEqualObjects(model.updatedBy, @"staff_owner_01");
    XCTAssertGreaterThanOrEqual([model metadataReadinessScore], 0.99);

    // Coordinate strict bounds guard
    XCTAssertTrue([PPBranchModel isValidLatitude:25.2605 longitude:51.4880]);
    XCTAssertFalse([PPBranchModel isValidLatitude:0.0 longitude:0.0]);
    XCTAssertFalse([PPBranchModel isValidLatitude:95.0 longitude:51.0]);
    XCTAssertFalse([PPBranchModel isValidLatitude:25.0 longitude:200.0]);
    XCTAssertFalse([PPBranchModel isValidLatitude:NAN longitude:51.0]);
    XCTAssertFalse([PPBranchModel isValidLatitude:25.0 longitude:INFINITY]);

    // Malformed coordinates ignored safely
    PPBranchModel *badCoords = [PPBranchModel fromDictionary:@{@"latitude": @(120.0), @"longitude": @(51.0)} withID:@"bad_coords"];
    XCTAssertFalse(badCoords.hasCoordinates);

    // Canonical code format check
    NSString *generated = [PPBranchModel canonicalBranchCodeForSeed:@"abc12345xyz"];
    XCTAssertEqualObjects(generated, @"PP-BRCH-ABC12345");

    // Partial metadata readiness must be strictly below 100%
    PPBranchModel *partial = [PPBranchModel fromDictionary:@{@"nameEn": @"Partial Only", @"code": @"PP-BRCH-PARTIAL1"} withID:@"partial_1"];
    XCTAssertLessThan([partial metadataReadinessScore], 0.5);
    XCTAssertTrue(partial.isCanonicalAdminBranch);

    // Emulator test fixtures, partner branches, and soft-archived branches are never canonical Admin branches
    PPBranchModel *emuFixture = [PPBranchModel fromDictionary:@{
        @"code": @"OFFICIAL-BRANCH-A",
        @"name": @{@"ar": @"official-branch-a", @"en": @"official-branch-a"},
        @"address": @"Emulator test address",
        @"isActive": @YES,
        @"isDefault": @YES
    } withID:@"official-branch-a"];
    XCTAssertTrue(emuFixture.isEmulatorTestFixture);
    XCTAssertFalse(emuFixture.isCanonicalAdminBranch);
    XCTAssertTrue([PPBranchModel isEmulatorFixtureBranchID:@"official-branch-stock-a"]);
    XCTAssertFalse([PPBranchModel isEmulatorFixtureBranchID:@"Sa75xrCKe7M7YMQjCfr1"]);

    PPBranchModel *partnerBranch = [PPBranchModel fromDictionary:@{
        @"nameEn": @"Partner Shop",
        @"ownerType": @"partner",
        @"providerId": @"provider_123"
    } withID:@"partner_branch_1"];
    XCTAssertTrue(partnerBranch.isPartnerOwned);
    XCTAssertFalse(partnerBranch.isCanonicalAdminBranch);

    PPBranchModel *deletedBranch = [PPBranchModel fromDictionary:@{
        @"nameEn": @"Archived Branch",
        @"isDeleted": @YES
    } withID:@"archived_branch_1"];
    XCTAssertTrue(deletedBranch.isDeleted);
    XCTAssertFalse(deletedBranch.isCanonicalAdminBranch);

    NSDictionary *serialized = [model toDictionary];
    XCTAssertEqualObjects(serialized[@"code"], @"PP-BRCH-DOHA0001");
    XCTAssertEqualObjects(serialized[@"managerId"], @"staff_manager_99");
    XCTAssertEqualObjects(serialized[@"managerName"], @"Sara Manager");
    XCTAssertEqualObjects(serialized[@"operatingHours"], @"08:00 - 22:00");
    XCTAssertEqualObjects(serialized[@"taxNumber"], @"QA-974000123");
    XCTAssertEqualObjects(serialized[@"crNumber"], @"CR-104928");
    XCTAssertEqualObjects(serialized[@"stockMode"], @"branch");
    XCTAssertEqualObjects(serialized[@"schemaVersion"], @(2));
    XCTAssertEqualObjects(serialized[@"revision"], @(4));
    XCTAssertEqualObjects(serialized[@"updatedBy"], @"staff_owner_01");
}

- (void)testStaffDocMultiBranchScopeAndPermissions {
    NSDictionary *staffDict = @{
        @"role": @"sales",
        @"status": @"active",
        @"displayName": @"Sales Representative",
        @"permissions": @[@"pos.view", @"pos.sell"],
        @"scope": @{
            @"global": @NO,
            @"branchIds": @[@"branch_doha_01", @"branch_wakrah_02"],
            @"defaultBranchId": @"branch_doha_01",
            @"branchPermissions": @{
                @"branch_wakrah_02": @[@"pos.view", @"pos.sell", @"pos.history"]
            }
        }
    };

    PPStaffDoc *doc = [[PPStaffDoc alloc] initWithDictionary:staffDict uid:@"staff_sales_1"];
    XCTAssertTrue(doc.isActive);
    XCTAssertFalse(doc.isAdmin);
    XCTAssertFalse(doc.hasGlobalScope);
    XCTAssertEqualObjects(doc.defaultBranchID, @"branch_doha_01");
    XCTAssertEqual(doc.assignedBranchIDs.count, 2);

    // Branch Access
    XCTAssertTrue([doc hasAccessToBranch:@"branch_doha_01"]);
    XCTAssertTrue([doc hasAccessToBranch:@"branch_wakrah_02"]);
    XCTAssertFalse([doc hasAccessToBranch:@"branch_unauthorized_99"]);

    // General vs Branch-Specific Permissions
    XCTAssertTrue([doc hasPermission:@"pos.sell" inBranch:@"branch_doha_01"]);
    XCTAssertFalse([doc hasPermission:@"pos.history" inBranch:@"branch_doha_01"]);
    XCTAssertTrue([doc hasPermission:@"pos.history" inBranch:@"branch_wakrah_02"]);
    XCTAssertFalse([doc hasPermission:@"pos.sell" inBranch:@"branch_unauthorized_99"]);
}

- (void)testStaffDocLocalizedRoleNames {
    NSDictionary *managerDict = @{@"role": @"branch_manager", @"status": @"active"};
    PPStaffDoc *manager = [[PPStaffDoc alloc] initWithDictionary:managerDict uid:@"m1"];
    XCTAssertEqualObjects(manager.role, PPStaffRoleBranchManager);

    NSDictionary *accountantDict = @{@"role": @"accountant", @"status": @"active"};
    PPStaffDoc *accountant = [[PPStaffDoc alloc] initWithDictionary:accountantDict uid:@"a1"];
    XCTAssertEqualObjects(accountant.role, PPStaffRoleAccountant);

    NSDictionary *warehouseDict = @{@"role": @"warehouse", @"status": @"active"};
    PPStaffDoc *warehouse = [[PPStaffDoc alloc] initWithDictionary:warehouseDict uid:@"w1"];
    XCTAssertEqualObjects(warehouse.role, PPStaffRoleWarehouse);

    NSDictionary *salesDict = @{@"role": @"sales", @"status": @"active"};
    PPStaffDoc *sales = [[PPStaffDoc alloc] initWithDictionary:salesDict uid:@"s1"];
    XCTAssertEqualObjects(sales.role, PPStaffRoleSales);
}

- (void)testPOSCartItemParsesDirectVariantOptionName {
    NSDictionary *itemDict = @{
        @"itemID": @"acc_123",
        @"name": @"طوق قطط",
        @"price": @45.0,
        @"quantity": @1,
        @"variantOptionName": @"صغير (S)"
    };
    PPPOSCartItem *item = [[PPPOSCartItem alloc] initWithDictionary:itemDict];
    XCTAssertEqualObjects(item.variantOptionName, @"صغير (S)");
    XCTAssertTrue(item.isVariant);
}

- (void)testPOSCartItemSynthesizesVariantOptionFromSnapshot {
    NSDictionary *itemDict = @{
        @"itemID": @"acc_456",
        @"name": @"قفص طيور",
        @"price": @120.0,
        @"quantity": @1,
        @"selectedOptionsSnapshot": @[
            @{
                @"optionName": @{@"ar": @"الحجم", @"en": @"Size"},
                @"valueName": @{@"ar": @"كبير (L)", @"en": @"Large (L)"}
            }
        ]
    };
    PPPOSCartItem *item = [[PPPOSCartItem alloc] initWithDictionary:itemDict];
    XCTAssertNotNil(item.variantOptionName);
    XCTAssertTrue([item.variantOptionName containsString:@"كبير"] || [item.variantOptionName containsString:@"Large"]);
    XCTAssertTrue(item.isVariant);
}

- (void)testPOSCartItemSynthesizesVariantOptionFromColorName {
    NSDictionary *itemDict = @{
        @"itemID": @"acc_789",
        @"name": @"صحن طعام",
        @"price": @25.0,
        @"quantity": @2,
        @"variantColorName": @"أزرق سماوي"
    };
    PPPOSCartItem *item = [[PPPOSCartItem alloc] initWithDictionary:itemDict];
    XCTAssertTrue([item.variantOptionName containsString:@"أزرق سماوي"]);
    XCTAssertTrue(item.isVariant);
}

- (void)testPOSCartItemParsesSizeAndWeight {
    NSDictionary *itemDict = @{
        @"itemID": @"acc_999",
        @"name": @"طعام جاف",
        @"price": @85.0,
        @"quantity": @1,
        @"size": @"M",
        @"weightText": @"2 كجم"
    };
    PPPOSCartItem *item = [[PPPOSCartItem alloc] initWithDictionary:itemDict];
    XCTAssertEqualObjects(item.size, @"M");
    XCTAssertEqualObjects(item.weightText, @"2 كجم");
    XCTAssertTrue(item.isVariant);
    XCTAssertTrue([item.variantOptionName containsString:@"M"]);
    XCTAssertTrue([item.variantOptionName containsString:@"2 كجم"]);
}

@end
