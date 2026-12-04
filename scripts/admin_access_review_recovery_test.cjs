const fs=require('node:fs'),assert=require('node:assert/strict');
const src=fs.readFileSync('PurePetsAdmin/Features/Providers/ProvidersView.swift','utf8');
const s=src.slice(src.indexOf('// MARK: - Official delivery access review'));
assert.match(s,/func verifyReviewerForRead\(/,'missing cached staff must be revalidated, not rejected without a read');
assert.match(s,/refreshCurrentStaff\s*\{/,'reuse canonical App Check and server staff verification');
assert.match(s,/func listRequestsWithSessionRecovery\(/);
assert.match(s,/verifyReviewerForRead\(force: true, epoch: epoch\)/);
assert.match(s,/FunctionsErrorCode\.unauthenticated/);
assert.match(s,/error\.domain == FunctionsErrorDomain/);
assert.match(s,/AccessReviewFailure/);
assert.match(s,/statePanel\(failureKey/);
assert.equal((s.match(/reviewDeliveryAccessRequest"\)\.call\(command\)/g)||[]).length,1,'decision writes must not be retried automatically');
assert.doesNotMatch(s,/guard visible, isCurrentReviewer else \{ invalidate\(\); failed = true; return \}/,'transient nil cache must not prevent a read');
for (const lang of ['en','ar']) {
 const strings=fs.readFileSync('PurePetsAdmin/'+lang+'.lproj/Localizable.strings','utf8');
 for(const key of ['sessionError','permissionError','connectionError','serviceError','responseError','decisionError','appCheckError','staleError'])
  assert.ok(strings.includes('"AccessReview_'+key+'"'),lang+': '+key);
}
console.log('PASS delivery review read recovery, fail-closed authorization, error classification and no mutation retry');
