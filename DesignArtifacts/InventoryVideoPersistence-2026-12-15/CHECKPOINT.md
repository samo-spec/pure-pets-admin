# Checkpoint — Admin Inventory Video Persistence

**Date:** 2026-12-15  
**Scope:** Pure Pets Admin iOS inventory editor; verify consumer Users iOS video compatibility.  
**Status:** Admin editor fix compiled successfully and the app was installed on the connected iPhone 13 Pro Max. Launch was attempted but iOS denied it because the device was locked. Production catalog persistence still depends on the Firebase callable deployment.

## Root cause

The Admin editor already had the MP4 picker/export, poster upload, Firebase Storage upload and ordered imageMeta request payload. PPInventoryCommandService.prepareProductSave includes imageMeta.

The failure was after the command:
1. The callable could report success and advance the product revision.
2. The Admin editor read the product back from the server.
3. The editor verified product existence/revision but did not compare the submitted video metadata with authoritative imageMeta.
4. It then committed the returned model, cleared recovery and completed/dismissed the editor even when the server had discarded the video metadata.

The December 14 Infra fix for catalog imageMeta create/update handling exists in local Infra source, but the previous handoff records that it was **not deployed to production**. A production callable still running the old behavior can continue to discard video metadata. The iOS client alone cannot make the production document contain the missing video fields.

## Admin iOS changes applied

Files:
- PurePetsAdmin/AccessorySection/PPAccessoryEditorView.swift
- PurePetsAdmin/ar.lproj/Localizable.strings
- PurePetsAdmin/en.lproj/Localizable.strings

Behavior:
- Added an authoritative post-save video readback check before commitSavedAccessory, recovery clearing, old-media cleanup or successful dismissal.
- Compares video count, canonical video URL, poster URL and media ID where present.
- On mismatch, keeps the uploaded MP4/poster references and editor draft, creates a fresh update command against the confirmed product revision, and persists it as the retry request.
- Shows a localized warning explaining that the product was saved but video metadata was not confirmed; it tells the operator not to upload the same video again.
- Reopening the editor restores pending video metadata/poster from the persisted recovery request, along with the original commerce payload and expected revision.
- A later Save retries the same product as an update with a fresh command ID and revision guard; it never creates a duplicate product.
- Fixed the Swift 6 Sendable closure capture by reading the already-staged commerce payload from the main-actor editor state rather than capturing the non-Sendable dictionary in the completion closure.

## Users iOS compatibility review

No Users iOS files were changed in this task. Existing local changes from the earlier mixed-media implementation were preserved.

Source review confirms:
- PetImageItem.itemWithMediaMetadata maps media_type=video, video_url and thumbnail_url.
- PPAccessoryViewerMediaItem carries the poster and video URL into PPMediaItem.
- The accessory detail viewer presents a play affordance and opens the shared AVPlayer-backed PPMediaViewer.
- Universal-cell video detection is implemented and gated by PPReusableVideoMediaEnabled; the code default is enabled. An explicit remote override can still disable universal-cell video display.

The Users app cannot render a video that is absent from the Firestore product's imageMeta. Once the catalog callable persists the mixed-media record, the existing consumer mapping can display it.

## Build / install / launch

- Shortcut: ios admin (no Xcode GUI opened).
- Workspace: PurePetsAdmin.xcworkspace.
- Scheme/configuration: PurePetsAdmin / Debug.
- Destination: SAM iPhone, iPhone 13 Pro Max, UDID 00008110-00046D640EB8401E.
- Bundle ID: Ali-Ahmed.PurePetsAdmin.
- Build result: **SUCCEEDED** after fixing two compile errors in the new editor recovery code.
- Shortcut verified the expected bundle ID and code signature before installation.
- First install attempt hit a transient CoreDevice remote-device connection error. A retry succeeded.
- Installation result: **SUCCEEDED**. CoreDevice returned installation URL file:///private/var/containers/Bundle/Application/3BB5BA59-860B-407B-87C0-F03C3B2AC2E1/PurePetsAdmin.app/.
- Launch result: **BLOCKED BY DEVICE LOCK**. iOS returned FBSOpenApplicationServiceErrorDomain / RequestDenied / Locked: the device was not, or could not, be unlocked.
- App process/UI runtime, login flow, and video editor interaction have therefore **not yet been verified**.
- Latest CLI build log: /Volumes/XCodeTemp/PurePetsCLI/Logs/ios-admin-20261215-195825.log.

## Verification performed

- 12 focused source-contract checks: **PASS**.
- Targeted git diff --check: **PASS**.
- Arabic and English .strings plutil -lint: **PASS**.
- Native Xcode build: **PASS**.
- Bundle identifier and code-signature verification: **PASS**.
- Physical device installation: **PASS**.
- App launch/UI smoke test: **BLOCKED — unlock the iPhone and retry launch**.
- Existing Users/Infra source inspected read-only.
- No direct Firestore write was added; catalog mutation continues through validateInventoryChange.
- No Users app, Infra source, Storage rules, or Firebase configuration was changed in this task.
- Production Firebase deployment/live document verification: **NOT RUN**.
- No product ID was supplied, so no particular production catalog document or orphaned Storage object was inspected.

## Important recovery note

For future saves, the editor keeps the staged video in its durable recovery request if readback drops it. A video uploaded during an earlier save that was already marked successful by the old client may have become an unreferenced Storage object; without its product ID or a reliable product-to-upload mapping, it cannot be safely reattached automatically.

## Next required steps

1. Unlock the SAM iPhone and keep it awake. Retry devicectl process launch for Ali-Ahmed.PurePetsAdmin; do not rebuild unless the source changes.
2. Once the app opens, smoke-test the inventory editor, reopen an existing product with video metadata, and confirm the video tile/poster is restored.
3. Deploy the already-prepared Infra validateInventoryChange mixed-media contract only after explicit current approval. Do not deploy Storage rules unless a separate rule change is identified.
4. Open the affected product, retry Save from the retained recovery state, and verify server readback contains both video_url/url and thumbnail_url.
5. Open the same product in Users iOS and verify universal-cell poster/play state, detail viewer playback, and the current PPReusableVideoMediaEnabled remote setting.
6. Only after successful readback should old media be cleaned up and the editor report success.


## Device launch update — 2026-12-16 01:39 +02:00

- User confirmed the iPhone was unlocked.
- CoreDevice device state: connected (SAM iPhone, iPhone 13 Pro Max).
- devicectl device process launch --device 00008110-00046D640EB8401E --terminate-existing Ali-Ahmed.PurePetsAdmin: **SUCCEEDED**; CoreDevice reported: Launched application with Ali-Ahmed.PurePetsAdmin bundle identifier.
- Installed-app verification: **PASS**; device reports Pure Pets Admin, bundle ID Ali-Ahmed.PurePetsAdmin, version 1.0, build 1.
- No build or reinstall was needed for this retry.
- This confirms the launch request was accepted. It does **not** replace a visual/runtime smoke test of login, inventory editor, or video behavior; those remain unverified.


## Runtime verification update — 2026-12-16 01:40 +02:00

- User confirmed the updated Admin home screen is visible.
- devicectl device info processes confirmed PurePetsAdmin running on the iPhone (PID observed: 7910).
- Installed-app inventory confirmed bundle Ali-Ahmed.PurePetsAdmin, version 1.0, build 1.
- Attempted the existing PurePetsAdmin Xcode test scheme through the simulator test runner; the host has no available iPhone simulator runtime, so simulator UI/unit test execution was blocked before tests started.
- Existing test targets contain no dedicated inventory video-persistence UI test. The 12 focused source-contract checks remain PASS; these are source assertions, not a substitute for an end-to-end Firestore write/readback.
- Next physical-device test: open Inventory, open the affected existing product whose video previously failed to retrieve, inspect the editor's media section, then retry Save only if the video draft is present. Confirm authoritative readback and Users-app rendering before calling the issue resolved.
- Firebase callable deployment and live Firestore readback remain NOT RUN. Do not claim production video persistence is fixed until backend deployment and a live document round-trip are verified.


## 2026-12-16 — Consumer/Admin detail mixed-media diagnosis

User reported the same catalog product displays its video in the Admin editor, but not in the Users Universal Cell or the Admin product-detail screen.

### Confirmed source causes

1. Admin product details — image-only gallery
   - PPInventoryItemDetailView.specimenImageURLs in PurePetsAdmin/AccessorySection/PPInventoryListView.swift reads item.imageURLsArray and falls back to PetAccessory.firstImageURL.
   - Both heroSpecimenStage and specimenLightboxView iterate that URL-only array and use AdminRemoteImage; there is no video page or player.
   - Admin PetAccessory.imageItems already reconstructs ordered image + video entries from imageMeta, including video_url and poster metadata. The detail screen bypasses it.

2. Users Universal Cell — single-media card contract
   - PPUniversalFirstMediaMetadata in PPUniversalCellViewModel.m returns one dictionary, preferring a video when PPReusableVideoMediaEnabled() is true.
   - PPUniversalCellViewModel exposes one imageURL, one optional videoURL, and one mediaMetadata dictionary. PPUniversalCardModel likewise exposes one image and one video URL, not a media collection.
   - The card renderer therefore cannot page between an image and a video for the same product. It can show a video as the card's one media item, but cannot show both as two items.
   - The feature flag defaults to enabled. A UserDefaults override under PPReusableVideoMediaEnabled can still disable video handling; no setter for that key was found in the searched Users source.

3. Editor preview is not proof of server persistence
   - PPAccessoryEditorViewModel calls restoreStandardInventoryRecovery() during initialization.
   - That method restores the pending request payload from UserDefaults, then calls restoreMediaDraft(from:); a pending MP4/poster can therefore appear in the editor even if authoritative Firestore imageMeta has not yet confirmed it.
   - The earlier validation record still says Firebase callable deployment and live Firestore readback were NOT RUN. No product ID was supplied, so the actual catalog document has not been checked.

### Worktree preservation

- No source files were changed during this diagnosis.
- Existing unrelated dirty files in both Admin and Users repositories were observed and left untouched.
- Do not infer that the product's video is persisted from the editor preview alone.

### Required verification

Obtain the affected product's exact accessoryID (or an unambiguous product name) and inspect the authoritative catalog document for:
- ordered imageMeta entries: one image and one video;
- video media_type, url/video_url, and thumbnail_url;
- legacy imageURLsArray image projection;
- revision and whether the video metadata is actually returned by a fresh read.

After that, update the Admin detail gallery and Users Universal Cell to consume the ordered mixed-media collection, preserving existing editor, card layout, reuse, and feature-flag semantics.


## 2026-12-16 — Admin detail mixed-media viewer implementation

### Source changes
- PurePetsAdmin/AccessorySection/PPInventoryListView.swift
  - Added a local PPInventoryDetailMedia projection that reads ordered item.imageMeta (image + video), uses thumbnail_url only as a video poster, and uses url/video_url for playback.
  - Preserves imageURLsArray as an image-only legacy fallback and de-duplicates images already represented by imageMeta.
  - Admin product-detail hero now pages through mixed media and identifies video pages.
  - Fullscreen gallery now renders images or native AVKit VideoPlayer; playback stops on page changes and gallery dismissal.
- PurePetsAdmin/ar.lproj/Localizable.strings and en.lproj/Localizable.strings
  - Updated media-inspection labels and added video labels for accessible Arabic/English actions.

### Static validation
- git diff --check passed for changed files.
- plutil -lint passed for both localized strings tables.
- Existing editor and save/recovery files were not modified in this pass.

### Build status
- ios-admin shortcut was invoked against the paired iPhone UDID 00008110-00046D640EB8401E.
- First attempt was interrupted by the command runner's 120-second limit.
- Subsequent attempts reached Firebase SwiftPM compilation but failed before compiling the Admin view:
  - stale/mismatched generated FirebaseFirestoreInternal.framework bridge header vs the checked-out Firebase Swift sources (Stages.swift now requires forceIndex);
  - another clean attempt reported SwiftPM package manifests under /Volumes/XCodeTemp/PurePetsCLI/SourcePackages being modified during package resolution.
- Generated Admin build caches were partially cleaned; no source package checkout was deleted.
- Multiple ios-users builds were observed running concurrently on the same machine; do not terminate those unrelated processes. One was actively unzipping GoogleAppMeasurement into the shared PurePetsCLI/SourcePackages directory.
- No Admin install/launch has succeeded yet. Re-run ios-admin only after the shared SourcePackages directory is no longer being modified, or use an isolated PUREPETS_BUILD_ROOT with an independently populated SourcePackages directory.
- Do not treat the build as successful until the shortcut reports successful install and launch.

### Production save confirmation
- The editor's pending-recovery UI is intentionally retained: it accurately reports that the server readback did not confirm video metadata and protects the local video draft from being lost.
- Local Pure Pets Infra/functions/validateInventoryChange.js already contains mixed-media imageMeta validation/persistence logic, but production deployment status is not verified.
- No Firebase deployment or Firestore mutation was performed. Production deployment remains approval-gated.


## 2026-12-16 — SwiftPM build isolation correction

- Confirmed the Admin workspace pins Firebase iOS SDK 12.12.1 while the shared CLI SourcePackages checkout had been moved to 12.17.0 by a different app build. This shared checkout violated the separate workspaces' Package.resolved contracts and caused mismatched Firebase Swift/Objective-C bridge headers.
- Updated /Users/mohammedahmed/bin/purepets-run so each iOS app defaults to its own SwiftPM checkout directory: SourcePackages/ios-users, SourcePackages/ios-admin, and SourcePackages/ios-pro. Added PUREPETS_SOURCE_PACKAGES_DIR as an explicit override and made the dry-run print the selected path.
- bash -n passed, and dry-runs for ios-admin, ios-users, and ios-pro all showed distinct SwiftPM paths.
- The isolated Admin checkout at /Volumes/XCodeTemp/PurePetsCLI/AdminIsolated/SourcePackages matches all 17 pinned revisions in the Admin Package.resolved, including Firebase 12.12.1.
- xcrun swiftc -frontend -parse passed for PPInventoryListView.swift.
- Full Admin build/install/launch is still pending. A separate iOS Users build is currently active; follow the one-native-build-at-a-time rule and retry Admin only after it exits. Use PUREPETS_BUILD_ROOT=/Volumes/XCodeTemp/PurePetsCLI/AdminIsolated and PUREPETS_SOURCE_PACKAGES_DIR=/Volumes/XCodeTemp/PurePetsCLI/AdminIsolated/SourcePackages to reuse the isolated, correctly pinned packages.


## 2026-12-16 — Build-volume constraint

- /Volumes/XCodeTemp is a dedicated 28 GiB volume with 0 bytes available (100% full). The internal Data volume has approximately 6.3 GiB free at the latest check.
- The AdminIsolated SourcePackages cache is approximately 718 MiB and all 17 revisions match Admin Package.resolved. The previous Admin DerivedData at /Volumes/XCodeTemp/PurePetsCLI/DerivedData/ios-admin is approximately 3.2 GiB and contains stale products from the earlier shared-package setup; it was not deleted.
- Local Admin build skill explicitly forbids cleaning/deleting DerivedData. No further DerivedData deletion or xcodebuild clean should be attempted.
- To continue, wait until the active iOS Users build exits (PID 44073 at last check), then copy the verified AdminIsolated/SourcePackages cache to a fresh build root on the internal Data volume and run the existing ios-admin shortcut with PUREPETS_BUILD_ROOT and PUREPETS_SOURCE_PACKAGES_DIR pointed to that fresh location. Check free disk first; do not start concurrent native builds.


## 2026-12-16 — Awaiting permission to stop stalled Users build

- A separate Pure Pets Users xcodebuild process (PID 47953, parent shell 47952) remains alive after its build log reports a missing provisioning profile at /Users/mohammedahmed/Library/Developer/Xcode/UserData/Provisioning Profiles/4dbd6796-eae0-4204-b617-f88911dfceea.mobileprovision and ends with BUILD FAILED.
- At last inspection the Users build had no active compiler children, but xcodebuild remained alive. Do not terminate it without user approval.
- User was asked whether this failed/stalled Users build may be stopped so the Admin build can proceed.
- Admin app has three matching local profiles; the team provisioning profile for Ali-Ahmed.PurePetsAdmin is valid through 2027-11-06. Admin project uses automatic signing and does not pin a specific profile UUID.
- Once the user approves stopping the Users process (or it exits naturally), check disk space, copy the verified 718 MiB AdminIsolated/SourcePackages cache to a fresh internal-disk build root, and run ios-admin with PUREPETS_BUILD_ROOT and PUREPETS_SOURCE_PACKAGES_DIR set to that root. Do not run concurrent native builds.


## 2026-12-16 — New Users build preempted Admin run

- The previously stalled Users xcodebuild exited naturally.
- Before Admin could start, a new Users xcodebuild started (PID 49168, parent shell 49166) using the Pure Pets Users workspace and the internal PurePetsAXOUsers DerivedData.
- Internal Data volume had approximately 4.7 GiB free at that point; XCodeTemp remained full.
- Do not run Admin concurrently. User has been asked whether to leave the Users build alone or stop it so Admin can take priority.
