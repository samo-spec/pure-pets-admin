"""Read-only source contracts for the Admin order and notification flow.

Native fixture assertions live in PurePetsAdminTests.m. Run these checks
independently of Xcode, Firebase credentials and network services.
"""
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1] / "PurePetsAdmin"


def read(file):
    return (ROOT / file).read_text(encoding="utf-8")


def block(source, start, end):
    return source.split(start, 1)[1].split(end, 1)[0]


APP = read("AppDelegate.m")
SCENE = read("SceneDelegate.m")
ROUTER = read("Shared/Routing/AdminRoute.swift")
DEST = read("App/AdminRouteDestinationView.swift")
DETAIL = read("Features/Payments/PaymentDetailView.swift")
PAYMENTS = read("Features/Payments/PaymentListView.swift")
MODEL = read("Payments/PPPaymentManagementModels.m")
QUEUE = read("Features/Fulfillment/FulfillmentListView.swift")
SERVICE = read("Fulfillment/PPFulfillmentService.m")
STRINGS = [read(f"{lang}.lproj/Localizable.strings") for lang in ["en", "ar"]]


class OrderLifecycleSafety(unittest.TestCase):
    def test_confirmed_pickup_can_retain_saved_coordinates(self):
        picker = read("Fulfillment/PPDeliveryPickupStoreSheet.swift")
        self.assertIn('self.selectedBranchId = currentBranchId ?? ""', picker)
        self.assertIn('onConfirm(viewModel.selectedBranchId.flatMap { $0.isEmpty ? nil : $0 })', picker)
        selected = block(DETAIL, "private func selectPickupStore(", "private func requestOfficialInitializationAction(")
        self.assertIn("guard confirmed, canManagePayments", selected)
        self.assertNotIn("guard let branchID", selected)
        self.assertIn("fulfillment === viewModel.officialFulfillment", selected)
        self.assertIn("pickupSelection = nil", selected)
        self.assertIn("guard let pickup = confirmedPickup", DETAIL)
        self.assertIn("pickupBranchID: pickup.branchID", DETAIL)
        self.assertNotIn("resolveDefaultUsersAppPickupBranch", DETAIL)

    def test_review_liability_and_revised_zero_are_independent(self):
        review = block(MODEL, "record.reviewedTotal =", "record.deliveredParcelCount = -1")
        for token in ("refundCapturedAmount", "originalTotal", "refundDue", "refundSettledAmount",
                      "refundAmount", "partially_refunded", "containsObject:reviewChild",
                      "due.doubleValue - settled.doubleValue"):
            self.assertIn(token, review)
        self.assertNotIn("refundReservedAmount", review)
        self.assertIn("self.officialOrderItems.count == 0 && !self.reviewCapturedAmount", MODEL)
        self.assertIn("self.reviewRefundRemaining <= 0", MODEL)
        self.assertIn('@"refund_due"', MODEL)
        self.assertIn("matchesFilters:resolvedFilters", read("Payments/PPPaymentManagementService.m"))
        for surface in (DETAIL, PAYMENTS):
            self.assertIn("record.reviewedTotal?.doubleValue ?? record.totalAmount", surface)
            self.assertIn("ReviewedOrderRefundSummary(record: record)", surface)
            self.assertIn("OrderReview_revised", surface)
        for key in ("captured", "settled", "refund", "complete"):
            self.assertIn(f'"OrderReview_{key}"', PAYMENTS)
        self.assertIn("textSize.isAccessibilitySize", PAYMENTS)
        self.assertIn(".accessibilityElement(children: .combine)", PAYMENTS)
        self.assertIn("viewModel.toggleMetricTriage(key)", PAYMENTS)
        self.assertIn(".accessibilityAddTraits(selected ? .isSelected : [])", PAYMENTS)
        self.assertIn("selectedOrderID = record.orderId", PAYMENTS)

    def test_partial_parcels_never_adopt_a_single_delivered_badge(self):
        self.assertIn('dictionary[@"fulfillmentSummary"]', MODEL)
        self.assertIn('summary[@"byStatus"]', MODEL)
        self.assertIn("total == known && total == record.parcelCount", MODEL)
        self.assertIn("self.deliveredParcelCount != self.parcelCount", MODEL)
        self.assertIn("OrderFlow_MultipleParcels", MODEL)
        for surface in (DETAIL, PAYMENTS):
            self.assertIn("record.parcelProgressTitle", surface)

    def test_custody_requires_evidence_and_pins_the_driver(self):
        for field in ("deliveryAssignedAt", "awaitingHandoverAt", "handedOverAt", "inTransitAt"):
            self.assertIn(f'hasDate(@"{field}")', SERVICE)
        self.assertIn("record.recoveryTargets.contains(targetStatus)", QUEUE)
        self.assertIn("currentRecord.recoveryTargets", QUEUE)
        self.assertIn("!record.recoveryTargets.isEmpty", QUEUE)
        self.assertIn("record.deliveryUserID isEqualToString:freshRecord.deliveryUserID", SERVICE)
        self.assertIn('payload[@"expectedDriverUid"] = record.deliveryUserID', SERVICE)
        self.assertIn('!officialFulfillment.deliveryUserID.isEmpty', DETAIL)
        self.assertIn("currentAdminCanViewPayments()", QUEUE)
        self.assertNotIn("session: AdminSession(source: PPAdminSessionSnapshot())", QUEUE)

    def test_footer_closes_only_the_five_terminal_states(self):
        terminal = block(QUEUE, "var isClosed: Bool", "var recoveryTargets:")
        self.assertEqual(set(re.findall(r'"([a-z_]+)"', terminal)),
                         {"cancelled", "failed", "returned", "rejected", "completed"})
        guidance = block(QUEUE, "private var statusGuidance:", "// 7. Sticky command dock")
        for token in ("isRecordLive", "currentRecord.isClosed", "PaymentDetail_ReadOnly_Title",
                      "canReviewHandover", "driverID.isEmpty", "delivery_requested", "payment_pending"):
            self.assertIn(token, guidance)
        self.assertNotIn("Fulfillment cycle finalized", QUEUE)

    def test_expanding_window_preserves_scope_and_lookahead(self):
        listener = block(SERVICE, "observeFulfillmentsWithLimit:(NSInteger)limit",
                         "- (void)fetchRecoveryOrdersWithCompletion:")
        for token in ("PPFulfillmentScopedQueries(db, staff, limit)", "PPFulfillmentMergeDocuments(groups, limit)",
                      "PPFulfillmentStaffSessionIsCurrent(staff)", "removeObjectForKey:@(index)"):
            self.assertIn(token, listener)
        self.assertIn("FIRFieldPath documentID] descending:YES", SERVICE)
        self.assertIn("[right.documentID compare:left.documentID]", SERVICE)
        self.assertIn("windowSize += 100", QUEUE)
        self.assertIn("observeFulfillments(limit: limit + 1)", QUEUE)
        self.assertIn("self.listenerGeneration == generation", QUEUE)
        self.assertIn("loaded.count > limit", QUEUE)
        self.assertIn("loaded.prefix(limit)", QUEUE)
        self.assertIn("r.parentOrderID.lowercased().contains(q)", QUEUE)
        self.assertIn("Fulfillment_NoLoadedMatches", QUEUE)
        self.assertLess(QUEUE.index("                        queueCoverage\n"), QUEUE.index("                        recordsFeedSection\n"))

    def test_target_session_checked_before_navigation_or_acknowledgment(self):
        for token in ("targetUid", "targetUID", "targetUserID", "notificationV2LogoutBarrierActive",
                      "self.sessionEpoch == app.notificationV2LifecycleEpoch",
                      "[self.targetUID isEqualToString:[FIRAuth auth].currentUser.uid]"):
            self.assertIn(token, APP)
        foreground = block(APP, "NSDictionary *payload = notification.request.content.userInfo;",
                           "didReceiveNotificationResponse:(UNNotificationResponse *)response")
        self.assertLess(foreground.index("pp_isNotificationPayloadRoutable"), foreground.index("acknowledgeOpen"))
        self.assertIn("pp_notificationContextForResponse:response", APP)
        self.assertIn("pp_notificationContextForResponse:connectionOptions.notificationResponse", SCENE)
        self.assertIn("routeToPaymentOrderID:pendingOrderID context:context", SCENE)
        self.assertIn("context.isCurrent, context.targetUID == session.uid", ROUTER)
        self.assertIn("activeNotification.notificationID == context.notificationID", ROUTER)
        self.assertIn("context.sessionEpoch", ROUTER)
        self.assertIn("guard !isBusy, routeIsCurrent", DETAIL)
        self.assertIn("requireServer: notificationContext != nil", DETAIL)
        self.assertIn("requireServer ? FIRFirestoreSourceServer", read("Payments/PPPaymentManagementService.m"))
        self.assertIn("guard let self, self.routeIsCurrent", DETAIL)
        self.assertIn("notificationContext?.acknowledgeIfCurrent()", DETAIL)
        manager = read("NotificationsSection/NotificationManager.m")
        self.assertIn("pp_notificationContextForInbox:model uid:safeUID", manager)
        self.assertEqual(manager.count("if (!session.isCurrent || error"), 2)

    def test_notification_payment_read_waits_for_foreground_verification(self):
        root = read("App/AdminAppRoot.swift")
        shell = read("App/AdminAppShell.swift")
        self.assertIn("notificationSessionStore: sessionStore", shell)
        self.assertIn("notificationSessionStore: notificationSessionStore", DEST)
        readiness = block(root, "func waitForNotificationOrderSession(", "func signOut()")
        self.assertIn("while restoreInFlight", readiness)
        self.assertIn("withCheckedContinuation", readiness)
        self.assertIn("for waiter in waiters { waiter.resume() }", root)
        self.assertIn("notificationOrderSessionWaiters.removeAll()", root)
        for token in ("context.isCurrent", "!isSigningOut", "restoreError == nil",
                      "session.uid == context.targetUID", "AdminRoute.paymentOrder(context.orderID).isAuthorized"):
            self.assertIn(token, readiness)
        load = block(DETAIL, "func loadData() {", "func reloadOfficialFulfillment()")
        self.assertLess(load.index("await notificationSessionStore.waitForNotificationOrderSession"),
                        load.index("self.fetchRecord(retriesRemaining:"))
        self.assertIn("guard let self, self.routeIsCurrent", load)

    def test_notification_interrupted_read_is_bounded_and_reauthorized(self):
        load = block(DETAIL, "func loadData() {", "func reloadOfficialFulfillment()")
        self.assertIn("loadRecord(retriesRemaining: notificationContext == nil ? 0 : 2)", load)
        self.assertIn("retriesRemaining > 0", load)
        self.assertIn("PPPaymentManagementService.isSessionChangedError(error)", load)
        self.assertIn("self.loadRecord(retriesRemaining: retriesRemaining - 1)", load)
        self.assertLess(load.index("self.loadRecord(retriesRemaining: retriesRemaining - 1)"),
                        load.index("self.errorMessage = error.localizedDescription"))
        self.assertLess(load.index("guard record.orderId == self.orderID"),
                        load.index("self.notificationContext?.acknowledgeIfCurrent()"))
        service = read("Payments/PPPaymentManagementService.m")
        self.assertIn("current == staff", service)
        self.assertIn("error.code == 412", service)
        preflight = block(service, "requireServer:(BOOL)requireServer", "FIRDocumentReference *orderRef")
        self.assertLess(preflight.index("requireServer && !PPPaymentStaffSessionIsCurrent(staff)"),
                        preflight.index("hasAnyPermission:"))
        self.assertIn('PPPaymentReadError(412, @"PPOrder_Error_SessionChanged")', preflight)

    def test_reminder_checks_live_epoch_and_lease(self):
        repeat = read("NotificationsSection/PPNewOrderAlertRepeat.m")
        self.assertIn("isCurrentReminderRequest:request", APP)
        self.assertIn("[self eligibleEpochForPayload:request.content.userInfo]", repeat)
        self.assertIn("PPRepeatIdentifierBelongsToEpoch(request.identifier, epoch)", repeat)
        self.assertIn('state[@"lease"] doubleValue', repeat)

    def test_support_only_uses_matched_notice_never_the_order_collection(self):
        self.assertIn('@"order_support_request"', APP)
        self.assertIn('case .chats, .supportThread, .orderSupportRequest: return ["support.view", "support.manage"]', ROUTER)
        self.assertIn("!context.prefersSupport, AdminRoute.payments.isAuthorized(for: session)", ROUTER)
        self.assertIn("route = .notifications", ROUTER)
        self.assertIn("PPAdminRouteToOrderSupportRequestNotification", APP)
        self.assertIn("routeToOrderSupportRequest:context", SCENE)
        self.assertIn("enqueueNotification(.orderSupportRequest(context)", read("App/AdminAppRoot.swift"))
        support = DEST.split("private struct AdminOrderSupportNotice", 1)[1]
        self.assertNotIn('collection("Orders")', support)
        self.assertNotIn("AdminPaymentDetailView", support)
        self.assertEqual(support.count("getDocument(source: .server)"), 2)
        for token in ('currentStaff.isActive()', 'currentStaff.hasAnyPermission(["support.view", "support.manage"])',
                      'staff.collection("inbox").document(context.notificationID)',
                      'row["targetUserID"] as? String == session.uid',
                      'meta["orderId"] as? String == context.orderID',
                      'meta["requestId"] as? String == context.requestID', 'context.acknowledgeIfCurrent()'):
            self.assertIn(token, support)
        for name in ("NotificationsListViewController", "NotificationDetailViewController"):
            inbox = read(f"NotificationsSection/{name}.m")
            self.assertIn("pp_notificationContextForInbox:", inbox)
            self.assertIn("if (context.isOrderSupport", inbox)
            self.assertIn("object:context", inbox)
            self.assertIn("PPAdminRouteToOrderSupportRequestNotification", inbox)

    def test_localization_parity_for_new_workflows(self):
        for key in ("OrderReview_revised", "OrderReview_captured", "OrderReview_settled",
                    "OrderReview_complete", "OrderReview_removedAll", "OrderFlow_MultipleParcels",
                    "OrderFlow_DeliveredParcels", "Fulfillment_LoadedScope", "Fulfillment_LoadEarlier",
                    "Fulfillment_NoLoadedMatches", "Fulfillment_Action_Payment", "Fulfillment_ReviewHandover",
                    "OrderSupport_Title", "OrderSupport_Status", "OrderSupport_Unavailable", "OrderSupport_Scope"):
            values = []
            for catalog in STRINGS:
                matches = re.findall(rf'^"{key}" = "([^"]+)";$', catalog, re.M)
                self.assertEqual(len(matches), 1, key)
                values.append(re.findall(r"%(?:ld|d|@)", matches[0]))
            self.assertEqual(values[0], values[1], key)


if __name__ == "__main__":
    unittest.main()
