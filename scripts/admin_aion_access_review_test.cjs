const fs=require('node:fs'),assert=require('node:assert/strict');
const s=fs.readFileSync('PurePetsAdmin/Features/Providers/ProvidersView.swift','utf8');
const section=s.slice(s.indexOf('// MARK: - Official delivery access review'));
assert.match(section,/struct AdminDeliveryReviewDecision: Identifiable/);
assert.match(section,/\.sheet\(item: \$decision\)/);
assert.doesNotMatch(section,/\.sheet\(isPresented: \$confirm\)/);
assert.match(section,/AdminDeliveryDecisionSheet/);
assert.match(section,/row\.command\(decision\.action, reason: reason\)/);
assert.match(section,/current\.revision == decision\.row\.revision/);
assert.match(section,/current\.actions\.contains\(decision\.action\)/);
assert.match(section,/guard !busy, isCurrentReviewer/);
assert.match(section,/AdminSurface\.background/);
assert.match(section,/PPBrandFont/);
assert.match(section,/\.safeAreaInset\(edge: \.bottom/);
assert.match(section,/\.presentationDetents\(\[\.large\]\)/);
for (const lang of ['en','ar']) {
 const l=fs.readFileSync('PurePetsAdmin/'+lang+'.lproj/Localizable.strings','utf8');
 for(const key of ['loadedRequests','decisionContext','reviewNotice','infoNotice','rejectNotice','reasonHint','submitting','location','transport','actions','revision','loading','ownRequest','unsupportedTransport'])
  assert.ok(l.includes('"AccessReview_'+key+'"'),lang+': '+key);
}
console.log('PASS AION access review presentation, immutable decision, revision checks, accessibility layout and bilingual keys');
