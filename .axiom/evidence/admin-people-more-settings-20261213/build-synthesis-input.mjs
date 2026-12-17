import fs from "node:fs";
const root = "/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/Pure Pets Admin/.axiom/evidence/admin-people-more-settings-20261213";
const portfolio = JSON.parse(fs.readFileSync(root+"/concept-portfolio.json","utf8"));
const synthesis = {
  baseConceptId:"C1",
  contributions:[
    {conceptId:"C1",mechanismId:"task-spine",compatibilityRationale:"Retains the strongest product-specific task model: branch context, customer metric, primary directory action, then supporting routes."},
    {conceptId:"C5",mechanismId:"native-grouped-ledger",compatibilityRationale:"Contributes native grouped-list semantics and low-noise row treatment without changing the task spine or route owners."},
    {conceptId:"C5",mechanismId:"settings-form-controls",compatibilityRationale:"Contributes a native appearance selector and dynamic form-control behavior for the existing UIKit Settings owner."},
    {conceptId:"C6",mechanismId:"truthful-state-ledger",compatibilityRationale:"Contributes explicit not-checked, not-verified, loading, stale, and failure wording without promoting diagnostics above the customer task."}
  ],
  coherenceReview:{
    status:"pass",
    reviewerId:portfolio.selection.assessmentReviewerId,
    observation:"The synthesis preserves the selected C1 task hierarchy, uses C5 only for native grouped rows and form controls, and uses C6 only for source-truth status semantics. All mechanisms share existing CommandCenterState, BranchContextStore, AdminSession, AdminRoute/AdminRouter, and PPSettingsViewController ownership. No new router, state store, backend, or permission policy is introduced. This is a sequential same-host coherence review, not independent attestation."
  }
};
fs.writeFileSync(root+"/synthesis-input.json",JSON.stringify({portfolio,synthesis},null,2));
console.log(JSON.stringify({baseConceptId:synthesis.baseConceptId,contributions:synthesis.contributions.map(x=>x.conceptId+"/"+x.mechanismId),portfolioConcepts:portfolio.concepts.length}));
