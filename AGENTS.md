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

For explicit `Apex UX` / `UXDesign Apex` requests, use the local APEX protocol and mandatory opening in the umbrella `docs/agent/ux-protocols/TRIGGER_ROUTING.md`; invoke `$apex` for that task only. For explicit `Orion UX` requests, invoke `$orion`. Preserve supplied targets, staff contracts, permissions and constraints. Unqualified native UI work retains default ORION routing.

## Freshness

When the umbrella brain is available, compare this repository HEAD with the recorded Admin snapshot and inspect only task-relevant changed ranges on mismatch.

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
