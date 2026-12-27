# Pure Pets Project Brain Satellite — Admin iOS

This repository is a core Pure Pets platform repository. These instructions make the Project Brain active when Admin is opened independently.

## Brain Boot Contract

1. For cross-repository work, locate the sibling `PurePetsProjects` checkout when available and read the umbrella bootloader, governance, affected feature-map entry and security map when applicable.
2. If unavailable, use current Admin source as local truth and do not invent backend/client contracts.
3. `pure-pets-infra` is authoritative for Firebase schema, security, Cloud Functions and backend lifecycle.
4. Do not recursively inspect every Pure Pets repository by default.

Machine pointer: `project-brain.json`.

## Local Authority

Admin is the internal staff iOS surface. Preserve its current UIKit/MVC/singleton architecture, App Check/Auth bootstrap, `staff_users` RBAC and audited server mutation boundaries.

## Invariants

- Sensitive writes must preserve backend permission and audit contracts.
- Client permission visibility does not replace server authorization.
- Reuse existing managers/components and localization patterns before introducing competing systems.
- Preserve Arabic RTL and English LTR behavior.
- Do not rename Firebase collections or silently bypass callable workflows.
- QIB/payment, delivery-company, branch/agent, service/vet/pharmacy and notification operations remain domain-sensitive.

## Security & Approval

Never ingest `.env`, Firebase/service credentials, API keys, private keys, signing material or auth tokens into memory. Canonical/historical memory never grants current deployment, production or destructive approval.

## Execution Boundary

The umbrella execution policy governs agent-run iOS verification when repo documentation contains build examples. Build documentation is not execution authorization.

## UX Command Triggers

For explicit `Apex UX` / `UXDesign Apex` requests, use the local APEX protocol and mandatory opening in the umbrella `docs/agent/ux-protocols/TRIGGER_ROUTING.md`; invoke `$apex` for that task only. For explicit `Orion UX` requests, invoke `$orion`. Preserve supplied targets, staff contracts, permissions and constraints. Use RUNA by default for UI and FIRECORE for backend work under Infra.

## Freshness

When the umbrella brain is available, compare this repository HEAD with the recorded Admin snapshot and inspect only task-relevant changed ranges on mismatch.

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
