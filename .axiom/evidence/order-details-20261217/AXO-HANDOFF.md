# AXIOM OMEGA — Order Details (Payment Details screen)

**Target:** Pure Pets Admin iOS  
**Screen identity:** Payment Details → Order Details  
**Selected source direction:** Adaptive Order Passport — compact identity header + capped item manifest + explicit expansion  
**Scope:** Payment Details → Order Details screen, its shared Admin slide-action component, and supporting English/Arabic localization entries.

## Current status

- Source implementation applied to the SwiftUI Payment Details screen.
- The Order Details action area now uses one shared slide-to-confirm component for official fulfillment, official-record initialization, and legacy payment/order state changes.
- One optional audit-note editor replaces repeated action prompts; blank input still resolves to the existing generated default note.
- The request-delivery path keeps the existing pickup-store controller and requires a second slide after a valid branch ID is selected.
- The first hero now leads with order number and order status, followed by the purchased items and their image thumbnails.
- The standalone Items section has been removed from the screen and merged into the hero.
- The hero shows at most two item rows by default; a visible Show all control reveals the remaining items.
- Total and payment method remain visible as secondary information.
- English and Arabic screen-localized Order Details strings were appended.
- English and Arabic slide-action prompts, progress states, audit-note guidance, pickup-store prerequisites and accessibility hints were added.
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
- Existing action identifiers, view-model/service methods, permissions, status transitions, audit-note defaults, pickup-store controller, branch ID payload and recovery paths remain unchanged; only the Order Details UI confirmation trigger was replaced.
- The company-delivery handoff remains available with its original guard and destination.
- The separate Fulfillment Orders screen and delivery screens were not changed.
- Payment/fulfillment models, backend Functions, Firebase schema, permissions and deployment were not changed.
- The shared legacy PaymentMgmt_Title_Details localization key was not renamed because Objective-C screens still reference it. A new OrderDetails_Title key is used only by this SwiftUI screen.

## Changed files

1. `PurePetsAdmin/Features/Payments/PaymentDetailView.swift`
2. PurePetsAdmin/Shared/Components/AdminSharedComponents.swift — shared AdminSlideActionButton
3. PurePetsAdmin/en.lproj/Localizable.strings — append-only additions
4. PurePetsAdmin/ar.lproj/Localizable.strings — append-only additions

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
- Exercise the new slide-to-confirm action states, threshold/reversal cancellation, duplicate activation lock, loading, failure/retry and background/disappearance recovery.
- Verify request_delivery: first slide opens pickup-store selection, confirmed branch ID enables the second slide, Change pickup store reopens selection, and cancellation never submits the transition.
- Verify Arabic RTL and English LTR, VoiceOver, Switch Control, Voice Control, accessibility Dynamic Type AX5, Reduce Motion, keyboard/note entry and narrow-width reflow.
- Inspect the actual Pending and Processing states at the target iPhone viewport.
- Verify product images against real orders containing valid `imageURL` snapshots, and confirm fallback behavior for historical records without URLs.
- Verify Arabic RTL, English LTR, mixed-script order references, AX5, VoiceOver, Switch Control, Reduce Motion and narrow-width reflow.
- Exercise refresh, image load/failure/cancellation, expanded item lists and the unchanged company-delivery handoff.
- Measure scrolling/image decode performance on the physical device.

## Source hashes after this change

- `PaymentDetailView.swift`: `dc70ef4d128aac1d14412faba720e555078881c47464fc075fe67a6b6a0b5c27`
- `AdminSharedComponents.swift`: `98e43acc131c4a553cf0bab24ac6fc5d737965f41daa61fede4a49374226608e`
- `en.lproj/Localizable.strings`: `dfe36cd1cf8fdee673ba773ff01081ec9735deac25d48c1606bbcd73a47d2028`
- `ar.lproj/Localizable.strings`: `a0ace20d79abe85891a1e69737268147eb21e7f1a350fd52ccc80b9f4863b42c`

**Proof note:** These hashes bind the current edited source bytes only. They are not native build evidence, rendered evidence, independent review or target certification.

## Slide-to-confirm action update — 17 December 2026

### Implemented interaction

- Added AdminSlideActionButton to AdminSharedComponents.swift; it is reusable outside the POS screen and does not modify the POS-private POSSlideToSaleButton.
- Every state-mutating action on Order Details now uses the shared slider: official transitions, missing-official-record initialization and legacy payment/order actions.
- Each slider displays its action title and supporting context above the track. A compact optional audit-note field is shared by the action list instead of repeating one field per action.
- The Order Details scroll view supports interactive keyboard dismissal so the optional audit-note field does not trap the operator away from the action controls.
- The thumb follows the finger, requires 88% travel, and resets on reversal or release below threshold. A local pending lock is set before the parent callback; existing view-model busy state remains authoritative.
- The accessible Button path exposes its busy/progress value as well as the action title, context and hint.
- Arabic RTL reverses the logical starting edge, drag direction and arrow. At accessibility Dynamic Type sizes the gesture is replaced by a vertically composed native Button; at other sizes the slider exposes an accessibility Button representation with the action title, context, hint and busy value.
- Reduce Motion snaps the thumb to rest without animation. Active drag intent is invalidated on action/context change, busy/enabled change, width change, layout-direction change, Dynamic Type, Reduce Motion, scene interruption and disappearance.
- The local pending lock is cleared on scene interruption and disappearance; the parent view-model busy state still blocks duplicate submissions while a server action remains in flight.\n- Destructive reject/cancel actions retain destructive tint and explicit textual action names.
- For request_delivery, the first slide selects a pickup store; a confirmed, non-empty branch ID is retained; the second slide submits the existing transition. A Change pickup store control remains available after selection.

### Contracts preserved

- PaymentDetailViewModel remains the owner of busy, error, success and order transition state.
- PPPaymentManagementService remains the permission authority.
- Existing official and legacy action identifiers and service calls remain unchanged.
- The optional note still trims whitespace, rejects non-empty notes shorter than three characters, and uses the existing generated default when blank.
- request_delivery passes the selected branchID unchanged to the existing transitionOfficialFulfillment call.
- Company-delivery navigation, refresh, retry, copy and item disclosure remain ordinary controls.
- POSFastSellView.swift was verified byte-identical to the pre-implementation snapshot.
- No backend, Firestore, model, permission, schema or deployment changes were made.

### Source-only validation

- 64/64 targeted source and localization assertions passed.
- swiftc -frontend -parse passed for the two edited Swift files. This is parser-only; it is not a typecheck or build.
- plutil -lint passed for English and Arabic localization files.
- git diff --check passed for the four changed source files.
- Focused AXIOM SwiftUI source audits reported no findings. These are static hints, not native certification.
- The motion contract is valid and its canonical source evidence matched.
- Four source files and their selected excerpts resolved by SHA-256. The repository target binding is not independently host-attested.
- The native UX contract is structurally valid with 100% domain coverage, but remains blocked/unverified for runtime-dependent checks.
- The Dynamic Type stress result is an approximate geometry model, not native Beiruti typography or UIKit metrics.
- The experience-path graph has 10 reachable steps and no graph hazards, but remains marked as needing user observations.

### Explicit proof boundary

No Xcode build, simulator, physical-device launch, VoiceOver runtime test, screenshot capture, performance profile or backend test was run. Xcode remains user-owned. Do not treat source parsing, static audits, modelled geometry or evidence hashes as proof of native compilation, visual quality, accessibility behavior or runtime correctness.

## Order Details action split follow-up — 17 December 2026

### Requested behavior applied

- Slide-to-confirm is reserved for the **next forward status** only.
- Official fulfillment progression actions using the slider: accept, start_preparing, mark_ready, request_delivery, and confirm_handover.
- Official reject and cancel_request actions are restored to the original PaymentDetailActionButton presentation and original confirmation-note prompt.
- The missing-official-record initialization flow follows the same split: accept slides; reject and cancel_request are ordinary buttons.
- Legacy order progression actions approve, processing, shipped, and delivered keep the slider. Legacy cancel and collectPayment return to the original buttons and confirmation prompt.
- The inline audit-note editor is shown only when a forward-status slider is available.
- Pickup-store change, Retry, company-delivery handoff, copy, refresh, and item expand/collapse remain ordinary controls.
- The forward-status allowlist is explicit. Unknown/future alternate actions default to the ordinary button, not the slider.

### Scope and contracts

- Only PurePetsAdmin/Features/Payments/PaymentDetailView.swift changed in this follow-up.
- AdminSlideActionButton implementation, POS screens, other screens, English/Arabic localization files, view-model service methods, backend contracts, permissions, status payloads, and Firestore were not changed.
- Request-delivery still requires pickup-store selection before its second slide and passes the selected branchID through the existing transition call.
- The original modal confirmation and audit-note validation path is restored for ordinary/destructive actions.

### Validation

- 30/30 targeted source assertions passed; 0 failed.
- swiftc -frontend -parse passed for the edited screen and shared component. Parser-only; not a build.
- plutil -lint passed for English and Arabic localization files.
- git diff --check passed.
- Repository search confirms all three AdminSlideActionButton call sites are confined to PaymentDetailView.swift.
- No Xcode build, simulator, physical-device run, screenshot capture, VoiceOver runtime test, or Instruments profile was performed.

### Follow-up source evidence

- PaymentDetailView.swift SHA-256: 3f3665262d03d7349fe3c5ef624d6d5eeaf812278cf691de8f2e4b143412951d
- Pre-follow-up source snapshot: .axiom/evidence/order-details-status-slider-20261217/pre-implementation/PaymentDetailView.swift
- Source QA: .axiom/evidence/order-details-status-slider-20261217/validation/source-checks.json

## Pinned Order Details status-action dock — 17 December 2026

### Requested behavior applied

- All available forward status slide confirmations are now rendered in a persistent bottom action dock, outside the Order Details ScrollView.
- Both official fulfillment progression and legacy order progression use the same pinned placement while retaining their original action IDs, labels, subtitles, tint, slider interaction, accessibility hints, busy state and callbacks.
- The dock is shown only when the user has payment-management permission and at least one forward status action is available. It is hidden during official-fulfillment loading/error states and when no forward status exists.
- The scrollable Order Details content remains in its original order: briefing, feedback, actions/status/audit note, overview, customer and payment sections.
- Reject/cancel and collect-payment ordinary buttons remain in the scrollable action section. The optional audit-note editor stays there as well.
- Change pickup store remains an ordinary button in the scrollable section. Request-delivery still uses the existing first-slide pickup selection and second-slide submission path.
- The dock respects the bottom safe area and keyboard region; its background extends behind the home-indicator area. The screen still extends through the top status-bar area.
- The existing copy toast is positioned inside the scroll-content region, above the dock, so it cannot cover the pinned slider.
- The scroll view, pull-to-refresh, interactive keyboard dismissal, section order, and existing scroll-content padding are unchanged.

### Scope and preserved files

- Only PurePetsAdmin/Features/Payments/PaymentDetailView.swift changed in this follow-up.
- AdminSlideActionButton in AdminSharedComponents.swift is byte-identical to the previous implementation.
- English and Arabic localization files are byte-identical to their previous implementation.
- No backend, model, Firestore, permission, status-transition, API, deployment, POS or other screen changes.

### Source-only validation

- 25/25 targeted assertions passed; 0 failed.
- Swift frontend parser passed for the edited screen and shared component. Parser-only; not a typecheck or Xcode build.
- English and Arabic localization lint passed.
- git diff --check passed.
- Static checks verified that both official and legacy slider call sites exist only inside the pinned dock and that the original scroll content is unchanged.
- No Xcode build, simulator, physical-device launch, screenshot capture, VoiceOver runtime test, keyboard-interruption runtime test, or Instruments profile was performed.

### Follow-up source evidence

- PaymentDetailView.swift SHA-256: 824a125268e33183d9cfd7cd4f34eb2a3b748a43eaed81c0c746bc8e213d3280
- Pre-follow-up source snapshot: .axiom/evidence/order-details-bottom-dock-20261217/pre-implementation/PaymentDetailView.swift
- Source QA: .axiom/evidence/order-details-bottom-dock-20261217/validation/source-checks.json

## Arabic RTL slide-confirmation layout fix — 17 December 2026

### Screenshot issue and correction

- The supplied Arabic Order Details screenshot showed the green confirmation thumb anchored on the left edge, while the RTL gesture handler expected a leftward drag. This made the initial handle placement inconsistent with the gesture direction.
- Fixed the shared AdminSlideActionButton track to anchor both the thumb and progress fill to SwiftUI's semantic leading edge. SwiftUI resolves leading to the right in RTL and the left in LTR.
- Kept the RTL thumb offset moving left and the LTR thumb offset moving right. RTL drag translation remains negative-to-positive normalized progress, so the thumb moves left toward completion.
- Kept the thumb inset and reserved track-text area on the semantic leading side; retained the RTL left arrow.
- No visual restyling: track, knob, typography, colors, corner radii, prompts, release threshold, completion threshold, haptics and callback contracts remain unchanged.
- Accessibility button fallback, VoiceOver representation, Dynamic Type behavior, gesture invalidation, scene interruption/recovery and busy state remain unchanged.

### Scope

- Shared fix: PurePetsAdmin/Shared/Components/AdminSharedComponents.swift.
- The previously applied pinned dock remains in PurePetsAdmin/Features/Payments/PaymentDetailView.swift.
- No model, backend, status transition, API, localization or permission changes.

### Validation

- 17/17 targeted source assertions passed; 0 failed.
- Swift frontend parser passed for the shared component and Order Details screen. Parser-only; not a typecheck or Xcode build.
- git diff --check passed.
- Static checks confirmed semantic-leading alignment for the thumb and fill, leftward RTL drag/offset, RTL arrow direction, preserved text clearance and unchanged gesture completion thresholds.
- No Xcode build, simulator, physical-device interaction, screenshot capture, VoiceOver runtime test or Instruments profile was performed.

### Evidence

- AdminSharedComponents.swift SHA-256: 7fca72c4408fdee60bb2a5b77432b1647780e2a08e5b62d27a99a20197211828
- PaymentDetailView.swift SHA-256: 824a125268e33183d9cfd7cd4f34eb2a3b748a43eaed81c0c746bc8e213d3280
- Pre-fix shared component snapshot: .axiom/evidence/order-details-rtl-slider-20261217/pre-implementation/AdminSharedComponents.swift
- Source QA: .axiom/evidence/order-details-rtl-slider-20261217/validation/source-checks.json
