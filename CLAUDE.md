# CLAUDE.md — Pure Pets Project Brain Satellite: Staff Admin iOS

This repository is the internal staff iOS application for Pure Pets (`pure-pets-49199`).

## Brain Boot Contract
1. For cross-repository context, locate sibling `PurePetsProjects` and read `AGENTS.md` and `docs/agent/INDEX.md`.
2. `pure-pets-infra` is authoritative for backend schema, rules, Cloud Functions, and lifecycle.
3. Machine pointer: `project-brain.json`.

## Admin Architecture
- Objective-C primary with UIKit/MVC/singleton architecture.
- App Check + Firebase Auth + `staff_users` RBAC.
- Sensitive writes route through audited Cloud Functions. Client UI permission checks do not replace server authorization.
- Execution policy: approved local CLI shortcuts for the six named Pure Pets Debug rebuild/install/launch workflows; all other iOS builds/tests retain the Xcode GUI policy.
- Arabic primary (RTL) / English secondary (LTR).

## Native Build/Run Routing — User-approved CLI shortcuts

**This section is authoritative and supersedes any earlier blanket Xcode-GUI-only prohibition, but only for the six named Pure Pets Debug rebuild/install/launch workflows.** An agent may execute a build only when the user explicitly invokes one of these shortcut names in the current turn. Do not open Xcode.app or Android Studio for these actions.

- `run ios users` → `$HOME/bin/run-ios-users`
- `ios admin` → `$HOME/bin/ios-admin`
- `ios pro` → `$HOME/bin/ios-pro`
- `android pro` → `$HOME/bin/android-pro`
- `android users` → `$HOME/bin/android-users`
- `android admin` → `$HOME/bin/android-admin`

Run the matching wrapper; do not reconstruct commands manually. The shared dispatcher uses `xcodebuild` + `devicectl` for iOS and Gradle + ADB for Android. Use the matching `.agents/skills/<shortcut>/SKILL.md` for the exact project target. `--dry-run` is non-executing; `--build-only` skips install/launch.

**Authorization boundary:** This covers Debug rebuild, install, and launch only. It does not authorize XCTest/UI tests, Android tests, archives, release signing/export, publishing, backend deployment, Firebase changes, or source edits. Generic requests to fix, audit, review, verify, or finish code do not automatically trigger a build.

**Execution safety:** Use a paired physical iPhone/iPad or authorized ADB device. If the device is unavailable or a command fails, report the blocker and preserve the log; never claim a build/install/launch step succeeded without its actual success result. Run one native build at a time. Do not clean, delete DerivedData/Gradle caches, or remove build databases. Apple provisioning updates require separate authorization.

All other iOS/iPadOS targets and workflows retain the existing Xcode GUI policy unless the user explicitly changes it.
