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
- Execution policy: Xcode GUI only on the user's currently connected physical iPhone/iPad for all iOS builds/tests. Never CLI, scripts, simulators, or external runners.
- Arabic primary (RTL) / English secondary (LTR).

## Mandatory iOS Build & Test Authority — Xcode GUI + Connected Device Only

For every iOS/iPadOS build, rebuild, clean build, unit test, UI test, archive, signing/export, install, launch, or runtime-verification workflow, use **Apple Xcode's graphical interface only** and the user's **currently connected physical iPhone or iPad** as the destination.

- Open the app's existing `.xcworkspace` in Xcode; never choose a simulator, generic destination, or another device.
- Select the currently connected physical device from Xcode's destination selector.
- Build, run, archive, and execute XCTest/UI tests only through Xcode's menus, toolbar, Test Navigator, and other Xcode GUI controls.
- **Never use Terminal, shell commands, scripts, or external runners for an iOS build/test or its install/launch.** This explicitly forbids `xcodebuild`, `swiftc`, `swift test`, `xcrun`, `simctl`, `devicectl`, Fastlane, shell wrappers, CI/cloud/remote build services, and alternative IDE/build systems.
- If the connected device is not visible in Xcode, Xcode's GUI is unavailable, or the build/test fails, stop and report the exact blocker. Never fall back to a simulator, command line, or another device.
- If a required test cannot run on the connected physical device through Xcode's GUI, mark it **BLOCKED / NOT RUN**; do not execute it elsewhere.
- Source inspection and code review are allowed, but they must never be reported as a successful build or test.

This rule applies to every local iOS/iPadOS project, all local agents, all delegated agents, and all future iOS targets. It overrides any conflicting build/test example elsewhere in the repository. Android, web, and backend workflows are unaffected.


## Xcode Build/Test Concurrency — User-Owned Exclusive Session

Default: agents do not build or test iOS apps. During implementation, review, audit, or delegation, remain source-only. Do not trigger Xcode Build, Test, Run, Archive, install, launch, or compile-triggering previews through GUI, MCP/IDE integrations, plugins, background tasks, scripts, or subagents. Generic requests to fix, audit, review, verify, or reach production-ready do not authorize a native build/test. Finish edits and report "Xcode build/test: NOT RUN — reserved for the user."

Only take the exclusive Xcode GUI slot after the user directly asks in the current turn for an agent-run iOS build/test, all source/delegated work is complete, and the user confirms Xcode is idle and may be taken over. One primary agent only; no parallel/subagent builds or second Xcode session. Never use CLI, simulator, other device, or external runner. Never clean/delete DerivedData or build.db/-wal/-shm to resolve a lock. If a lock appears, stop, do not retry/clean/delete, and return control to the user. See docs/agent/governance/IOS_XCODE_GUI_ONLY.md.
