# AXIOM OMEGA — Team IAM design selection

**Selected pair:** Roster Ledger (Team Members) + Authority Spine (IAM Roles).

## 1,000-point comparison

| Screen | Selected | Alternatives |
|---|---|---|
| Team Members | **Roster Ledger — 957** | Role Clusters — 818; Split Inspector — 750 |
| IAM Roles | **Authority Spine — 957** | Clearance Lanes — 841; Permission Atlas — 736; Split Inspector — 748 |

The dimension weights total exactly 1,000. Candidate scores are structured expert judgments, not measured user outcomes; the full dimension breakdown is in selection-benchmark.json.

## Why this pair

The two screens serve different primary questions and should not be forced into one visual topology:

- **Team Members:** “Who is this person, and what access do they currently hold?” The flat roster keeps identity/contact first and exposes status, role, permission count and scope in one stable reading row.
- **IAM Roles:** “What authority does this role carry, and where does it sit in the hierarchy?” The rank spine preserves descending rank order while making tier, provenance, assignees and permission coverage independently legible.

They share one semantic grammar: native navigation, Beiruti typography, existing PP semantic tokens, restrained crimson, compact search/filter rails, opaque surfaces, and hairline-separated rows.

## Rejected mechanisms

- **Role Clusters:** adds disclosure steps to person lookup and makes one-person search results harder to scan.
- **Clearance Lanes:** foregrounds tiers at the expense of continuous rank comparison and introduces custom-role grouping edge cases.
- **Permission Atlas:** useful as an analytical comparison tool, but too wide/dense as the default iPhone role catalog; retain the existing permission matrix sheet as the drill-in.
- **Split Inspector:** introduces selected-entity and pane-restoration state, has no iPhone advantage, and is not validated against the UIKit-hosted navigation owner.

## Implementation boundary

Only the presentation composition of:
- `PurePetsAdmin/Features/Customers/StaffManagementView.swift`
- `PurePetsAdmin/Features/Customers/AdminRoleRankSecurityLevelsView.swift`

No changes to ViewModel data ownership, Firebase listeners/rules, IAM catalog, callable names/payloads, authorization guards, navigation owners, editor sheets, or other screens.

## QA truth

The benchmark is a structured expert heuristic, not measured usability data. All six concept PNG renders now pass integrity checks and are bundled in prototypes/prototype-bundle-verified.zip. Split Inspector was reconstructed at 780×852 after the archive transfer damaged its original PNG. Xcode 27.2 and the iOS SDK are installed, but there is no Simulator runtime and disk headroom is low. Source-level validation can proceed; native runtime, VoiceOver, physical-device RTL and performance claims must remain unverified until run in the user's Xcode/device environment.
