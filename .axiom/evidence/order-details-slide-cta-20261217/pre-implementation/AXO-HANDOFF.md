# AXIOM OMEGA — Order Details (Payment Details screen)

**Target:** Pure Pets Admin iOS  
**Screen identity:** Payment Details → Order Details  
**Selected source direction:** Adaptive Order Passport — compact identity header + capped item manifest + explicit expansion  
**Scope:** The attached Payment Details screen only.

## Current status

- Source implementation applied to the SwiftUI Payment Details screen.
- The first hero now leads with order number and order status, followed by the purchased items and their image thumbnails.
- The standalone Items section has been removed from the screen and merged into the hero.
- The hero shows at most two item rows by default; a visible Show all control reveals the remaining items.
- Total and payment method remain visible as secondary information.
- English and Arabic screen-localized Order Details strings were appended.
- Targeted source checks, localization parsing and the existing payment-workspace contract tests pass.
- **Native Xcode build, physical-device rendering, VoiceOver runtime, motion capture and performance profiling remain BLOCKED/UNVERIFIED.** Pure Pets reserves Xcode for the user-owned GUI; no CLI build or simulator was started.
- **OMEGA visual selection/certification remains BLOCKED/UNVERIFIED.** No native candidate renderer or same-viewport prototype captures were available, so no 1,000-point or 100,000-point score is claimed.

## Implemented design

1. Order number is the first identity anchor and remains copyable.
2. Current order status sits beside the order number when width permits; it stacks below when text size or available width requires it.
3. Items are integrated into the same hero, with a count and stable thumbnail frames.
4. The first two item rows are visible by default. Additional items are revealed through an explicit accessible disclosure.
5. Total and payment method remain in a compact secondary row, switching to a stacked layout when necessary.
6. The existing company-delivery handoff CTA remains in the hero with its existing route, guard, busy state and accessibility identifier.
7. Reduce Motion is respected by the item disclosure animation. Product images use the existing AdminRemoteImage/Kingfisher cache and cancel-on-disappear behavior.

## Product image diagnosis and fix

The checkout order-line builder already snapshots an `imageURL` string into each new item. The admin record model preserves the item dictionaries. The old PaymentDetailItemRow did not receive any image URL and always rendered a static shipping-box symbol; it never invoked AdminRemoteImage.

The new row reads the snapshot's `imageURL` and compatible legacy aliases/arrays, validates HTTP(S) URLs, and passes the URL to the shared AdminRemoteImage pipeline. Missing or invalid URLs retain a fixed-size shipping-box placeholder. No per-item catalog reads, model changes, Firestore writes or backend edits were added.

**Legacy-data boundary:** Older order snapshots that never stored a product image URL will still show the fallback placeholder. This implementation intentionally does not query the live catalog for historical orders.

## Preserved behavior and explicit exclusions

- AdminPaymentDetailView and the existing payment route remain unchanged.
- The official fulfillment action section, action services, permissions, status transitions, audit and recovery paths were not modified.
- The company-delivery handoff remains available with its original guard and destination.
- The separate Fulfillment Orders screen and delivery screens were not changed.
- Payment/fulfillment models, backend Functions, Firebase schema, permissions and deployment were not changed.
- The shared legacy PaymentMgmt_Title_Details localization key was not renamed because Objective-C screens still reference it. A new OrderDetails_Title key is used only by this SwiftUI screen.

## Changed files

1. `PurePetsAdmin/Features/Payments/PaymentDetailView.swift`
2. `PurePetsAdmin/en.lproj/Localizable.strings` — append-only additions
3. `PurePetsAdmin/ar.lproj/Localizable.strings` — append-only additions

## Validation performed

- `git diff --check` on the three changed target files: passed.
- `plutil -lint` on both localization files: passed.
- `python3 scripts/admin_payment_workspace_contract_test.py`: 6 tests passed.
- Targeted source assertions: order title, merged Items section, image URL mapping, shared image loader, capped disclosure, Reduce Motion, preserved company-delivery handoff and existing action paths all passed.
- All nine newly added localization keys occur exactly once in each language.
- Protected fulfillment-owned Admin paths show no changes.

A repository-wide `git diff --check` also reports a pre-existing trailing-whitespace line in `PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift`; that file is outside this task and was not modified.

## Remaining verification

- Build and run through the user-owned Xcode GUI.
- Inspect the actual Pending and Processing states at the target iPhone viewport.
- Verify product images against real orders containing valid `imageURL` snapshots, and confirm fallback behavior for historical records without URLs.
- Verify Arabic RTL, English LTR, mixed-script order references, AX5, VoiceOver, Switch Control, Reduce Motion and narrow-width reflow.
- Exercise refresh, image load/failure/cancellation, expanded item lists and the unchanged company-delivery handoff.
- Measure scrolling/image decode performance on the physical device.

## Source hashes after this change

- `PaymentDetailView.swift`: `ed238d01078c157370648a7b178f9aea096e756afbfbe8d91f2eea724ee5803e`
- `en.lproj/Localizable.strings`: `e6f20606215c1fc8c3197750408d90b5b800fa5ac7759add7f818a9fc99b6369`
- `ar.lproj/Localizable.strings`: `b63ad0dfa1f9982f3ad2d7104010f61cb3e18fb78fdaa2217c2c52198d12d4e2`

**Proof note:** These hashes bind the current edited source bytes only. They are not native build evidence, rendered evidence, independent review or target certification.
