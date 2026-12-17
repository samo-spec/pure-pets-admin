# AXIOM OMEGA — Pure Pets Admin People / More / Settings

**Target:** Pure Pets Admin iOS  
**Reference screens:** People, More, System/Application Settings (Arabic RTL)  
**Selected direction:** Operational Spine  
**Selected base:** C1 Task Spine  
**Synthesis:** C1 task hierarchy + C5 Native Ledger rows/form controls + C6 truthful status semantics

## Current status

- Source and route audit completed.
- Six distinct concept architectures rendered at the same 393×852 per-screen viewport (1215×852 triptych PNGs).
- Comparative 1,000-point benchmark completed; C1 scored 827, C6 807, C5 788, C2 744, C3 727, C4 704.
- Supreme artifact bytes verified.
- Invention portfolio converged with C1 selected and C1/C5/C6 eligible at concept-design level.
- Source implementation has **not** started. Xcode and xcodebuild were active on the Mac; no competing build was launched and no source files were changed.
- Independent reviewer provenance, native Xcode runtime, VoiceOver/AX5, and target certification remain unverified.

## Selected design

### People
Branch context → customer count + directory primary action → distinct POS customer, staff, and chat rows → neutral governance explanation.

Use `CommandCenterState.currentSnapshot`, not the loaded-only `snapshot`, so last known customer count remains visible during refresh/failure. If no snapshot exists, present truthful loading/unavailable/retry state. Keep `AdminRoute.users` separate from `AdminRoute.customerManagement`.

### More
Branch context → compact signed-in identity → profile/operations rows → one dominant System Settings action → communication, governance, commerce, language, and session groups.

Remove static Live badge and blue/cyan broadcast gradient. Keep all existing route IDs and authorization checks.

### Settings
Current identity → truthful platform status ledger → Light/Dark/System native segmented control → separate language and haptics rows → portals, cache, and session.

Firestore is neutral until a successful server-source check. Cloud Functions remains not checked. App Check remains not verified here. Remove the hard-coded email fallback.

## Source-backed defects

1. Settings writes integer `PPAdminThemeStylePreference`, while AppDelegate reads legacy string `themePreference`.
2. SceneDelegate applies `UIUserInterfaceStyleUnspecified` to new windows, potentially overriding the saved selection.
3. People count uses a loaded-only snapshot and can disappear during refresh/failure even though `currentSnapshot` retains it.
4. Static green governance dot and Live broadcast badge imply unverified states.
5. Settings falls back to a hard-coded administrator email when current-user email is missing.
6. Telemetry rows use fixed heights/fonts and can clip Arabic at larger Dynamic Type.
7. Initial Firestore status must not be green before a server check.

## Source ownership and preserved contracts

- People and More: `AdminAppShell.swift`, existing SwiftUI owners.
- Settings: `PPSettingsViewController.m`, existing UIKit owner.
- Branch: `BranchContextStore.shared`.
- Customer count/refresh: `CommandCenterState`.
- Identity/permissions: `AdminSession`.
- Authorization: `AdminRoute.isAuthorized(for:session)`.
- Navigation: existing `AdminRouter`, `AdminRouteDestinationView`, and `PPAdminRouteFactory`.
- Theme: centralize the existing integer preference in `PPThemeRefresh.h/.m`; apply to AppDelegate and every SceneDelegate window.
- No backend, Firebase, API, index, or data-model changes.
- Preserve the iPad-specific composition and the existing global five-item tab bar.
- Preserve pre-existing untracked `DesignArtifacts/ServiceDetailsViewer/AXIOM-OMEGA-1.3.0/*` work.

## Planned source files

1. `PurePetsAdmin/App/AdminAppShell.swift`
2. `PurePetsAdmin/ThirdParty/PPCells/PPSettingsViewController.m`
3. `PurePetsAdmin/ThirdParty/PPStyles/PPThemeRefresh.h`
4. `PurePetsAdmin/ThirdParty/PPStyles/PPThemeRefresh.m`
5. `PurePetsAdmin/AppDelegate.m`
6. `PurePetsAdmin/SceneDelegate.m`
7. `PurePetsAdmin/ar.lproj/Localizable.strings` (append-only)
8. `PurePetsAdmin/en.lproj/Localizable.strings` (append-only)

## Validation required

- People: loaded count, retained count during refresh, no snapshot, error/retry, all route permissions, distinct users/POS destinations.
- More: profile, operations, settings, broadcast, notifications, accounting, audit, catalog, listings, adoption, signing out.
- Settings: System/Light/Dark persistence across cold launch and new scenes; Firestore idle/loading/success/error/session change; not-checked Functions; not-verified App Check; missing email; language; haptics; cache; logout.
- Accessibility: VoiceOver names/values/hints, focus order, 44pt targets, Dynamic Type through AX5, Reduce Motion, increased contrast.
- Localization: Arabic RTL, English LTR, mixed-script email/version/IDs, long labels.
- Adaptivity: iPhone, iPad, split view, rotation, safe areas and tab dock clearance.
- Performance: stable SwiftUI row identity, no image decoding in route rows, no duplicate Firestore reads, no custom animation loops.

## Motion decision

No custom animation. Keep native navigation and native control feedback. No ambient pulse, no decorative entrance, no looping status. Async states use system progress feedback. Reduce Motion has identical meaning because no content depends on motion.

## Execution boundary

Do not modify source while the user-owned Xcode build is active. Do not launch `xcodebuild`, stop Xcode, or reset the repository. After Xcode is idle, apply the bounded source edits, inspect the diff, run static checks, and hand the build back to the user for native Xcode verification. Never claim build/device success without the actual Xcode result.

## Evidence directory

`Pure Pets Admin/.axiom/evidence/admin-people-more-settings-20261213/`

Key artifacts:
- `mission-request.json`
- `source-snapshot.json`
- `behavior-ledger.json`
- `context-validation.json`
- `acceptance-criteria.json`
- `concept-c1.json` … `concept-c6.json`
- `prototype-c1.png` … `prototype-c6.png`
- `comparative-review.json`
- `art-direction.json`
- `design-spec.json`
- `selection-record.json`
- `implementation-contract.json`
- `native-ux-contract.json`
- `motion-contract.json`
- `supreme-packet.json`
- `supreme-verification.json`
- `specialist-*.json`
- `source-change-map.json`

**Proof note:** The 827/1,000 score is a comparative design judgment, not a measured usability score. The independent-verification dimension is 0/100. Supreme artifact bytes are verified, but native target certification is not.
