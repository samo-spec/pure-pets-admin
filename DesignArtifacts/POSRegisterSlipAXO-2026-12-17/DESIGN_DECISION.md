# AXIOM OMEGA 1.3.0 — Design Decision Dossier (`CommandPOSDeck` Emerging Register Slip)

- **Target:** `CommandPOSDeck` (`registerLedger` + `registerActions`) in `Pure Pets Admin/PurePetsAdmin/Features/CommandCenter/AdminCommandCenterScreen.swift`
- **Baseline:** `baseline/current-pos-card.jpg` (disconnected equal-width 18pt rounded cards separated by a 12pt gap)
- **Selected Direction:** **`S6` — Precision Emerging Register Slip**

## 9-Specialist Synthesis

1. **Product DNA & Retail Physics:** A POS register is one physical instrument—the live sales ledger is a slip emerging from the checkout terminal, not an unrelated summary card floating above a button.
2. **Spatial & Optical Geometry:** Insetting the sales slip (`14pt` per side on iPhone, `16pt` on iPad, `6pt` at AX1–AX5) places its flat `0pt` bottom edges well inside the flat top tangent of the `18pt` continuous burgundy CTA; a `2pt` z-layered tuck behind an opaque CTA base eliminates @2x/@3x subpixel seams.
3. **Material & Lighting Craft:** Open-bottom 3-sided `.continuous` hairline (`UnevenRoundedRectangle` top `16pt`, bottom `0pt`), warm top blush tint, `16pt` bottom ambient-occlusion shadow rising from the burgundy seam, recessed `3pt` slot-mouth gradient tucked inside the CTA top rim, and subtle top specular edge on the CTA shoulders.
4. **Motion & Continuity:** Expanding `CommandPOSHomeFigures` uses `.spring(response: 0.32, dampingFraction: 0.86)` gated by `accessibilityReduceMotion` so the sales slip smoothly glides taller upward out of the anchored CTA without moving the CTA's slot geometry. Zero `repeatForever` loops.
5. **Brand & Typography Fidelity:** 100% bound to `AdminSurface`, `AdminType`, `PPBrandFont` (`Beiruti`), `CommandPOSHomeShortcutTheme`, and existing `AdminPOS_*` localization keys.
6. **RTL / LTR & Adaptive Layout:** Fully symmetric horizontal inset works identically in Arabic RTL and English LTR; applies cleanly to both iPhone single-column and iPad `usesColumns` two-column layouts while keeping iPad `QuickScan` spaced below the CTA.
7. **Accessibility & Contrast:** Increased contrast strengthens the 3-sided slip boundary; AX1–AX5 narrows inset to `6pt` to preserve reading width; all VoiceOver identifiers, labels, values, hints, and keyboard shortcuts remain unchanged.
8. **Native Engineering & State Preservation:** Zero backend/store changes; preserves loading, zero-sales, populated sales, expanded breakdown, missing branch, error/retry/retained figures, and `canSell`/`canView`/restricted states.
9. **Adversarial Critique Across 6 Prototypes (`S1`–`S6`):**
   - `S1` (Flush + Contact Shadow): Clean baseline, slightly muted slot depth at the CTA rim.
   - `S2` (Recessed Slot Collar): Rejected—external maroon collar reads heavy/skeuomorphic.
   - `S3` (Perforated Receipt Guide): Rejected—dashed line adds noise and visually cuts the slip off above the CTA.
   - `S4` (Tactile Rim + Occlusion): Strong material depth; carried forward into `S6`.
   - `S5` (Pure Geometry Control): Rejected—without open-bottom hairline and occlusion shadow, the slip dissolves into the white deck surface near the seam.
   - **`S6` (Winner):** Combines `S1`'s crisp geometry, `S4`'s occlusion depth + CTA specular rim, and an ultra-subtle internal slot-mouth shadow inside the CTA's top edge—verified across Arabic Light, Expanded, Dark, English LTR, and iPad 2-Column PNGs.
