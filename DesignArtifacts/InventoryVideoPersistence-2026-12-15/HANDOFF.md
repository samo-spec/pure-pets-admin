# Handoff — Admin Inventory Video Persistence

## Current result

- Admin inventory editor mixed-media readback safeguard is implemented.
- ios admin built successfully without opening Xcode.
- The signed app installed successfully on SAM iPhone (iPhone 13 Pro Max, UDID 00008110-00046D640EB8401E).
- Launch was denied by iOS because the device was locked. Unlock it, keep it awake, then retry launch; do not rebuild unless source changes.
- Firebase catalog callable deployment remains outstanding, so production video persistence is not yet repaired.

## Start here

- Admin source: PurePetsAdmin/AccessorySection/PPAccessoryEditorView.swift
- Admin localization: PurePetsAdmin/ar.lproj/Localizable.strings, PurePetsAdmin/en.lproj/Localizable.strings
- Task evidence: DesignArtifacts/InventoryVideoPersistence-2026-12-15/
- Latest build log: /Volumes/XCodeTemp/PurePetsCLI/Logs/ios-admin-20261215-195825.log
- Backend authority: sibling Pure Pets Infra/functions/validateInventoryChange.js
- Consumer reader: sibling Pure Pets Users IOS/Pure Pets/MainApp/Accessories/AccessFiles/PPAccessoryViewerModels.swift, PetAccessory.m, PetImageItem.m, PPAccessoryViewerComponents.swift, Shared/Components/PPMediaViewer.swift

## Why the original video disappeared

The previous Admin success path trusted a successful command response and revision readback without checking whether the video entry survived in imageMeta. The catalog backend's older production behavior dropped imageMeta on create and omitted it on update. The local Infra mixed-media fix exists but the December 14 handoff records no production deployment.

## Retry behavior now

- The expected video entry is compared with authoritative readback by video URL, poster URL, media ID when available, and item count.
- A mismatch leaves recovery intact, retains the uploaded Storage URLs, avoids deleting old media and creates a fresh update request using the confirmed revision.
- Reopening the editor hydrates the pending image/video draft from the recovery payload, restores its commerce payload and revision, and keeps Save retry bound to the same product.
- The Swift 6 non-Sendable capture was removed; the staged commerce payload is read from editor state on the main queue.
- Once backend persistence is live, retry Save. Only a matching readback releases recovery and allows normal completion.

## Consumer behavior

The current Users iOS mixed-media path already maps video metadata to the accessory detail viewer and universal cell. The universal-cell path is controlled by PPReusableVideoMediaEnabled (default on; a remote override may turn it off). Do not bypass that existing control without a separate product decision.

## Latest device state

- Build: PASS.
- Bundle ID and codesign verification: PASS.
- Install: PASS.
- Launch: BLOCKED by iOS because the phone was locked.
- Next immediate action: unlock SAM iPhone and retry launch for Ali-Ahmed.PurePetsAdmin.
- No runtime UI/video playback test has yet been completed.

## Deployment boundary

Do not deploy Infra or Storage rules from this handoff without explicit approval. The user authorized the Admin rebuild/install/launch workflow; production backend deployment is a separate action.

## Preservation

- baseline/ contains the exact Admin editor and localization working copies from immediately before this task.
- pre-existing-target-diff.patch records pre-existing local modifications to the target files.
- implementation-only-editor.patch, implementation-only-arabic.patch, and implementation-only-english.patch contain only this task's delta relative to those working-copy baselines.
- The Admin worktree already contained uncommitted changes before this task. Do not reset, clean, stage or overwrite unrelated work.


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
