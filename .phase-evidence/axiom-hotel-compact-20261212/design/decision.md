# AXIOM OMEGA — Pets Hotel Compact Disclosure

## Target and baseline
- Target: `PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift`
- Integration seam: `CommandHotelDeck` and `CommandHotelUnifiedCard`
- Baseline SHA-256: `fbdbc48d03910894dec1eeac51aaa7f261c6abbbe791ecc5fc34ade7a31018d7`
- Scope: presentation-only redesign of the Pets Hotel section in the Admin iOS command center.

## Product outcome
Keep hotel operations legible at a glance without allowing this section to dominate the command center. The default state is compact and collapsed. One explicit disclosure reveals the full room-status and daily-flow detail. Reception remains directly actionable in both states.

## Structural concepts considered
1. **Compact disclosure (selected):** one integrated hotel identity, compact occupancy signal, persistent reception action, one disclosure for secondary metrics and daily flow.
2. **Occupancy ring:** capacity gauge as the dominant visual instrument; rejected because the ring consumes vertical area while adding little value in the zero-room state.
3. **Operational ribbon:** horizontal metrics rail; rejected because important data becomes partially hidden by horizontal scrolling and the layout competes with the command center's vertical reading path.
4. **Reception-first hub:** reception CTA dominates, metrics are secondary; rejected because it weakens the occupancy overview and overweights one workflow.
5. **Exception-led summary:** surface only active exceptions; rejected because a quiet state could be misread as all-clear and the user explicitly needs room/guest counts available.
6. **Split accordions:** independent occupancy and daily-flow disclosures; rejected because two disclosure controls add cognitive and interaction cost for one coherent hotel section.

AXIOM Paradigm Genome confirmed all 15 concept pairs were structurally divergent across the supplied eight signatures. This is a comparison of the authored concepts only; market originality is not verified.

## Selected composition
- Remove the duplicate outer section header + inner card title.
- Integrate eyebrow, title, subtitle, hotel route and a single expand/collapse control into one compact header.
- Keep a compact occupancy/empty/loading/unavailable signal visible.
- Keep the reception action visible while collapsed and expanded.
- On expansion, reveal all six existing room/guest metrics, the conditional special-care indicator, and today's arrivals/departures.
- Use two metric columns on iPhone, three on regular-width iPad, and one at accessibility Dynamic Type sizes.

## Preserved contracts
- `AdminPetsHotelViewModel.shared` remains the sole metrics/data owner.
- Preserve `onRoute`, `onOpenReception`, `onOpenArrivals`, and `onOpenDepartures`.
- Preserve all six status metrics, occupancy percentage/progress, special-care indicator, reception, arrivals and departures.
- Preserve loading, no-registered-rooms, and unverified-data states.
- No Firestore/Firebase changes, schema changes, permission changes, route changes, or business-logic changes.
- Preserve Arabic RTL and English LTR, Dynamic Type, VoiceOver names/values/hints, and Reduce Motion behavior.

## AXIOM findings and proof boundary
- AXIOM OMEGA strategy and nine specialist contracts were loaded.
- Experience Physics graph: six reachable steps, four terminal actions, no declared graph hazards. No participant observations were supplied; usability is not empirically certified.
- Optical typography calibration: Beiruti is declared; native optical measurement remains required. The advisory line-height floor is 1.25.
- Native Swift source audit: parse-only syntax validation passed. Lexical hints elsewhere in the 8k-line file are not attributed to this hotel section without source-specific evidence.
- The available host has no AXIOM prototype renderer or independent reviewer lane. Therefore the six-concept rendered competition and independent visual proof remain unverified; no AXIOM certification is claimed.

## Acceptance checks
- Collapsed by default and materially shorter than the baseline section.
- Disclosure expands/collapses without reloading hotel data or changing routes.
- Reception is reachable in either state.
- All six metrics, special care, arrivals and departures remain reachable when expanded.
- Arabic/English and accessibility-size layouts remain adaptive.
- Reduced Motion skips spatial animation.
- Build on the connected physical iPhone; report device/runtime proof separately from compile proof.
