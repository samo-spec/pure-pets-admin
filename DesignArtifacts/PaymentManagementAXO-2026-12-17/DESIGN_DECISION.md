# AXIOM OMEGA 1.3.0 — Admin Payment Management Redesign Dossier

- **Target:** `AdminPaymentListView` (`Pure Pets Admin/PurePetsAdmin/Features/Payments/PaymentListView.swift`)
- **Baseline Screenshot:** `baseline/current-payment-management.png`
- **Baseline Source SHA-256:** `e320b11ca36ed9e6b82d0821fcae2c1ab64377538d35d51e9920b8a2ddf861d9`

## 1. Perceptual & Forensic Autopsy (Baseline Defects)
1. **49% Chrome Overhead Above First Order:** 185pt passive hero card + separate search bar + separate `Order status` / `All` date row + tall filter strip left barely 1.7 order cards visible on iPhone.
2. **Non-Interactive Summary Metrics:** `5 Pending` and `1 Processing` were dead static `StatPill`s that did not filter the queue on tap.
3. **Clipped Horizontal Filter Rail:** `...essing | Shipped | Delivered | Failed | Cancelled | Refunded` had no `ScrollViewReader` anchoring, clipping leading status chips off-screen.
4. **Missing Payment Rail Identity & Low-Density Cards:** Every card showed the identical red `doc.text` icon and omitted the payment method (`Cash` / `QIB`) despite the search placeholder inviting payment-method search.
5. **Engineering Defects:** Per-cell `NumberFormatter` & `RelativeDateTimeFormatter` allocations during scroll, broken `Spacer()` inside `ScrollView`, duplicate error text beneath `AdminErrorBanner`, and 3 `axiom audit-source` findings (`deprecated-onchange-signature`, `unstructured-task`, `main-thread-blocking`).

## 2. Six Mechanisms Explored Across Three Rounds
| Round | ID | Mechanism | Verdict |
|---|---|---|---|
| **R1** | `P1-triage-ledger` | Interactive KPI tray + single hairline-grouped ledger container | Rejected: row boundaries blur when open-request escalations appear |
| **R1** | `P2-slim-bar` | Slim status pills + leading-stripe cards (drops full chip rail) | Rejected: loses one-tap access to Paid/Failed/Refunded |
| **R2** | `P3-sticky-lens` | Sticky Search+Chips chrome + receipt-slip cards | Rejected: heavy chrome reduces visible cards to 3 |
| **R2** | `P4-segmented` | Segmented priority tabs + `More ▾` overflow menu | Rejected: hides Failed/Refunded behind an extra tap |
| **R3** | `P5-hig-control` | Stripped native HIG grouped list (benchmark control) | Rejected: drops triage counts, items, and method identity |
| **R3** | **`P6-cockpit`** | **Interactive 3-Column KPI Triage Tray + Unified Search/Date Toolbar + Scroll-Synced Chip Rail + High-Signal Financial Order Cards (with Payment Method, Tabular Top-Line Amount, Escalation Bar) + Adaptive iPad 2-Column Grid** | **SELECTED WINNER** (4 full orders visible above fold on iPhone; 2-column grid on iPad; full AR/EN & Light/Dark parity) |
