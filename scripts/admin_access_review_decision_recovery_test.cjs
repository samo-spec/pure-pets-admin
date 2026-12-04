const fs=require('node:fs'),assert=require('node:assert/strict');
const s=fs.readFileSync('PurePetsAdmin/Features/Providers/ProvidersView.swift','utf8').split('// MARK: - Official delivery access review (server-authoritative)')[1];
assert.match(s,/case FunctionsErrorCode\.failedPrecondition\.rawValue:/);
assert.match(s,/case FunctionsErrorCode\.aborted\.rawValue:/);
assert.match(s,/DELIVERY_DRIVER_TARGET_ACCOUNT_INACTIVE/);
assert.match(s,/Active applicant and fleet required\./);
assert.match(s,/func recoverDecisionFailure\(/);
assert.match(s,/await load\(\)/);
assert.match(s,/decisionFailureKey/);
assert.match(s,/try await verifyReviewerForRead\(epoch: epoch\)/);
assert.equal((s.match(/httpsCallable\("reviewDeliveryAccessRequest"\)/g)||[]).length,1,'one write invocation only');
for(const lang of ['en','ar']) {
 const l=fs.readFileSync('PurePetsAdmin/'+lang+'.lproj/Localizable.strings','utf8');
 for(const k of ['approvalEligibilityError','approvalRegistrationError','approvalStaffGrantError','approvalFleetError','decisionPreconditionError','decisionConflictError','decisionRefreshed'])
  assert.ok(l.includes('"AccessReview_'+k+'"'),lang+': '+k);
}
console.log('PASS decision error classification, authorized read reconciliation, one write invocation and localization');
