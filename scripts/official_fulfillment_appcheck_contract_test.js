const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname, '../PurePetsAdmin/Fulfillment/PPFulfillmentService.m'), 'utf8');
const view = fs.readFileSync(path.join(__dirname, '../PurePetsAdmin/Features/Payments/PaymentDetailView.swift'), 'utf8');
assert.match(source, /@import FirebaseAppCheck;/);
assert.match(source, /static BOOL PPFulfillmentIsUsableAppCheckToken/);
assert.match(source, /componentsSeparatedByString:@"\."/);
assert.match(source, /tokenForcingRefresh:forceRefresh/);
assert.match(source, /FIRFunctionsErrorCodeUnauthenticated/);
assert.match(source, /PPFulfillmentCallOfficialWithAppCheck\(callable, payload, staff, YES, completion\)/);
assert.match(source, /PPFulfillmentStaffSessionIsCurrent\(staff\)/);
for (const name of ['staffTransitionOfficialFulfillment','staffInitializeAndTransitionOfficialFulfillment','staffGetOfficialFulfillmentPickupOptions']) {
  const at = source.indexOf('HTTPSCallableWithName:@"' + name + '"');
  assert.ok(at >= 0, name);
  assert.match(source.slice(at, at + 1800), /PPFulfillmentCallOfficialWithAppCheck\(callable, payload, staff, NO,/);
}
assert.match(view, /case 419:/);
assert.match(view, /func reloadOfficialFulfillment\(\) \{\s*loadData\(\)/);
console.log('Official fulfillment App Check source contract passed');
