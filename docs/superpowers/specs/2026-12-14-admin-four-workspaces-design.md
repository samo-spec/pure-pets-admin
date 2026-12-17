# Pure Pets Admin — Four Workspace Redesign

Date: 2026-12-14  
Direction: **Branch-aware Task Spine / Adaptive Workbench**

## Intent

Redesign People, Work, Operations and More as four distinct native workspaces. Each should expose its real next task, preserve all authorized routes, and make branch scope clear without introducing a second navigation or data owner.

## Approaches considered

- **Task Spine (selected base):** one primary task anchor, then a visible grouped route ledger. Best direct access on iPhone.
- **Lifecycle Conveyor:** a sequence of operational stages. Rejected because most routes are independently permissioned and the app has no per-stage completion state.
- **Exception-First Radar:** a verified health signal above tasks. Retain only the truthful rule; reject a permanent status-first screen because it duplicates Command Center and may be unavailable.
- **Capability Atlas:** permission-filtered tile map. Rejected because it weakens the primary task and becomes a generic icon grid.
- **Branch Lens:** explicit branch/global scope. Retain as a shared context rule, not a replacement page architecture.
- **Adaptive Split Workbench:** retain for iPad regular widths: leading section index and task/content pane. On iPhone and compact widths, use a single column.

## Selected design

The iPhone reading path is: existing page header → branch context → one workspace task anchor → grouped route ledger → existing global tab dock. People anchors the customer directory; Work anchors point of sale; Operations anchors delivery; More anchors administrator identity and Settings. Secondary routes remain direct and visible.

On iPad regular widths, the workspace uses a section index and a task/content pane. The index selects a content group inside the same screen; it does not create a new route stack. At compact multitasking widths or AX5, the screen returns to a single vertical list.

## Screen-specific structure

- **People:** current customer count from `CommandCenterState.currentSnapshot`; primary action to `.users`; separate rows for `.customerManagement`, `.staff`, `.chats`. Remove duplicate governance card and static green indicator.
- **Work:** primary point-of-sale action; execution and sales history; payments and payment settings; inventory routes for accessories, food, live pets, pharmacy and wanted pets. Add `.wantedPets` to `AdminTab.routes(for:)` so tab availability matches the existing screen, without changing `AdminRoute` permissions.
- **Operations:** delivery primary action; partner, care/service, branch/network and platform groups. Remove static active-shift status. Show a health attention cue only when the existing `currentSnapshot.health` is attention/partial and Command Center is authorized.
- **More:** administrator identity; Settings primary action; communication, governance and catalog groups; existing language and logout behavior. Remove the static Live badge and unrelated broadcast gradient.

## Visual and interaction rules

Use Beiruti and existing `AdminType`; use PP semantic tokens only. Primary crimson is limited to the main action, focus and selected state. Surfaces are opaque with restrained separators. No decorative gradients, glass, ambient loops or random category colors. Route rows are at least 56pt high and every actionable target is at least 44pt. Text wraps at large sizes. Arabic uses logical leading/trailing and mixed-script branch code `#AMD` is isolated LTR.

Motion is limited to a 140ms ease-out section-selection highlight on iPad. No entrance animation or animated content reordering. Reduce Motion makes selection immediate.

## Preserved ownership

`AdminRoute` and `AdminRouter` own permissions and navigation; `BranchContextStore` owns branch context; `CommandCenterState` owns metrics and health; `AdminSession` owns identity and permissions; `V6GlobalTabBar` remains the global dock. Settings remains the existing UIKit destination. No backend, Firebase, API or data-model changes.

## Verification boundary

Six concept boards were rendered and compared at a common iPhone viewport; C6 also has iPad portrait and landscape concept boards. These are design prototypes, not native app captures. Xcode build, runtime, VoiceOver, AX5, dark mode, motion interruption and device performance remain unverified because Xcode is user-owned.

**Approval required before production source edits.**
