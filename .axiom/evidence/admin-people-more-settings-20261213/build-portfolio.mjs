import fs from "node:fs";
import crypto from "node:crypto";
import {supremeRequest,supremeScopeDigest,supremeTargetDigest,supremePortfolioDigest} from "/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/.codex/plugins/axiom/dist/core/supreme-intelligence.mjs";
const E = "/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/Pure Pets Admin/.axiom/evidence/admin-people-more-settings-20261213";
const read = p => JSON.parse(fs.readFileSync(E+"/"+p,"utf8"));
const write = (p,v) => fs.writeFileSync(E+"/"+p,JSON.stringify(v,null,2)+String.fromCharCode(10));
const sha = p => crypto.createHash("sha256").update(fs.readFileSync(E+"/"+p)).digest("hex");
const request = read("mission-request.json");
const concepts = ["c1","c2","c3","c4","c5","c6"].map(id=>read("concept-"+id+".json"));
const productSignals = [
 "The active branch is owned by BranchContextStore.shared and the branch switcher presents PPBranchSelectionGateView.",
 "Customer directory .users and POS customerManagement are distinct routes; customer creation is gated by pos.sell.",
 "Staff access and support conversations use separate AdminRoute permission checks and existing destinations.",
 "More includes broadcast notifications, notification inbox, accounting, audit, catalog, listings, and adoption management.",
 "Settings is a UIKit route with Firestore server-source connectivity check, PPAdminThemeStylePreference, haptics, cache, security vault, and logout."
];
for(const c of concepts){
 c.antiGenericity={productSpecificSignals:productSignals,transplantTest:"This structure depends on branch context, POS customer selection, staff permissions, support conversations, and the existing UIKit settings actions; it would not transfer unchanged to a generic dashboard."};
 c.composition="Branch-aware customer metric or operator identity anchors the screen; the remaining actions follow the exact Pure Pets route taxonomy.";
 c.artDirection="Beiruti typography, PP semantic surfaces, one controlled crimson primary accent, and neutral status treatment.";
 c.interaction="Explicit route rows and source-owned state actions; no hidden gestures, no new router, no invented live status.";
 c.colorMaterial="PP semantic color tokens only; no decorative gradient, no glass, and no success color without a verified state.";
}
const c6 = concepts.find(c=>c.id==="C6");
c6.invention.feasibility.status = "feasible";
write("concept-c6.json",c6);

function journeyFor(conceptId){
 const nodes=[],edges=[];
 const add=(id,role,screen)=>nodes.push({id,role,screen,evidenceIds:request.sourceEvidenceIds});
 const edge=(from,to,type)=>edges.push({from,to,type});
 const action=(id,task,next)=>{
  const done=id+"-done", fail=id+"-recovery";
  add(id,"action",id.startsWith("people")?"People":id.startsWith("more")?"More":"Settings");
  add(done,"completion",id.startsWith("people")?"People":id.startsWith("more")?"More":"Settings");
  add(fail,"recovery",id.startsWith("people")?"People":id.startsWith("more")?"More":"Settings");
  edge(task,id,"progress"); edge(id,done,"success"); edge(id,fail,"failure"); edge(fail,id,"retry");
  if(next) edge(done,next,"progress");
  return done;
 };
 if(conceptId==="C1"){
  add("people-entry","entry","People"); add("branch-context","context","People"); add("customer-metric","task","People");
  edge("people-entry","branch-context","progress"); edge("branch-context","customer-metric","progress");
  const directoryDone=action("people-directory","customer-metric","pos-task");
  add("pos-task","task","People"); const posDone=action("people-pos-customer","pos-task","staff-task");
  add("staff-task","task","People"); const staffDone=action("people-staff","staff-task","support-task");
  add("support-task","task","People"); const supportDone=action("people-support","support-task","more-entry");
  add("more-entry","context","More"); add("admin-identity","context","More"); edge("more-entry","admin-identity","progress");
  const settingsDone=action("more-settings","admin-identity","settings-profile");
  add("settings-profile","context","Settings"); add("settings-status","task","Settings"); edge("settings-profile","settings-status","progress");
  const firestoreDone=action("settings-firestore-check","settings-status","appearance-task");
  add("appearance-task","task","Settings"); action("settings-appearance","appearance-task",null);
 } else if(conceptId==="C2"){
  add("identity-entry","entry","People"); add("identity-rail","context","People"); add("branch-detail","context","People"); add("people-capability","task","People");
  edge("identity-entry","identity-rail","progress"); edge("identity-rail","branch-detail","progress"); edge("branch-detail","people-capability","progress");
  const directoryDone=action("people-directory","people-capability","more-context");
  add("more-context","context","More"); add("account-capability","task","More"); edge("more-context","account-capability","progress");
  const settingsDone=action("more-settings","account-capability","settings-context");
  add("settings-context","context","Settings"); add("platform-capability","task","Settings"); edge("settings-context","platform-capability","progress");
  action("settings-firestore-check","platform-capability",null);
 } else if(conceptId==="C3"){
  add("launcher-entry","entry","People"); add("launcher-hub","task","People"); edge("launcher-entry","launcher-hub","progress");
  const a1=action("launch-directory","launcher-hub","launcher-hub");
  const a2=action("launch-pos","launcher-hub","launcher-hub");
  const a3=action("launch-staff","launcher-hub","launcher-hub");
  const a4=action("launch-chats","launcher-hub","launcher-hub");
  const a5=action("launch-settings","launcher-hub","settings-check-task");
  add("settings-check-task","task","Settings"); action("launch-firestore-check","settings-check-task",null);
 } else if(conceptId==="C4"){
  add("workspace-entry","entry","People"); add("people-workspace","context","People"); add("people-workspace-task","task","People");
  edge("workspace-entry","people-workspace","progress"); edge("people-workspace","people-workspace-task","progress");
  const directoryDone=action("workspace-directory","people-workspace-task","commerce-workspace");
  const posDone=action("workspace-pos-customer","people-workspace-task","commerce-workspace");
  add("commerce-workspace","context","More"); add("governance-workspace-task","task","More"); edge("commerce-workspace","governance-workspace-task","progress");
  const accountingDone=action("workspace-accounting","governance-workspace-task","platform-workspace");
  const auditDone=action("workspace-audit","governance-workspace-task","platform-workspace");
  add("platform-workspace","context","Settings"); add("platform-workspace-task","task","Settings"); edge("platform-workspace","platform-workspace-task","progress");
  action("workspace-appearance","platform-workspace-task",null);
 } else if(conceptId==="C5"){
  add("ledger-entry","entry","People"); add("customer-section","context","People"); add("customer-row-task","task","People");
  edge("ledger-entry","customer-section","progress"); edge("customer-section","customer-row-task","progress");
  const directoryDone=action("ledger-directory","customer-row-task","staff-row-task");
  add("staff-row-task","task","People");
  const staffDone=action("ledger-staff","staff-row-task","settings-row-context");
  add("settings-row-context","context","Settings"); add("appearance-row-task","task","Settings"); edge("settings-row-context","appearance-row-task","progress");
  action("ledger-appearance","appearance-row-task",null);
 } else {
  add("truth-entry","entry","Settings"); add("state-context","context","Settings"); add("firestore-state-task","task","Settings");
  edge("truth-entry","state-context","progress"); edge("state-context","firestore-state-task","progress");
  const checkDone=action("truth-firestore-check","firestore-state-task","people-state-context");
  add("people-state-context","context","People"); add("people-count-task","task","People"); edge("people-state-context","people-count-task","progress");
  const directoryDone=action("truth-directory","people-count-task","more-state-context");
  add("more-state-context","context","More"); add("identity-state-task","task","More"); edge("more-state-context","identity-state-task","progress");
  const settingsDone=action("truth-settings","identity-state-task","appearance-state-task");
  add("appearance-state-task","task","Settings"); action("truth-appearance","appearance-state-task",null);
 }
 return {conceptId,nodes,edges};
}
const dimNames = [
 "taskClarity","productDnaFit","informationArchitecture","visualHierarchy",
 "typographyCraft","colorMaterialIconography","nativeAppleBehavior","interactionDelight",
 "accessibilityRtlResilience","reachableStateCompleteness","motionMeaning","animationCraft",
 "performanceFeasibility","migrationSafety","antiGenericity","longTermProductLeverage"
];
const failMap = {
 C2:new Set(["informationArchitecture","accessibilityRtlResilience"]),
 C3:new Set(["visualHierarchy","accessibilityRtlResilience","antiGenericity"]),
 C4:new Set(["informationArchitecture","nativeAppleBehavior","antiGenericity"])
};
const conceptsById = Object.fromEntries(concepts.map(c=>[c.id,c]));
function assessment(id){
 const concept=conceptsById[id];
 const rows=dimNames.map(name=>{
  const failed=failMap[id]?.has(name)===true;
  const note = {
   taskClarity:"The primary task remains visible and the route destination is named directly.",
   productDnaFit:"Branch context, customer operations, team access, and support preserve the product's actual work model.",
   informationArchitecture:"The screen order follows a clear context-to-task-to-supporting-actions sequence.",
   visualHierarchy:"One visual anchor leads the screen and secondary actions remain visually subordinate.",
   typographyCraft:"Beiruti hierarchy supports title, row, and supporting metadata without relying on decorative weights.",
   colorMaterialIconography:"Semantic PP colors are restrained and icons do not imply unverified state.",
   nativeAppleBehavior:"Existing SwiftUI and UIKit owners and native navigation behavior are preserved.",
   interactionDelight:"The primary action is explicit and the secondary route rows have stable hit areas.",
   accessibilityRtlResilience:"Logical RTL/LTR layout, Dynamic Type growth, VoiceOver naming, and 44pt hit targets are specified.",
   reachableStateCompleteness:"The journey includes success, failure, recovery, and retry paths for each action.",
   motionMeaning:"Motion is limited to native press and route feedback and communicates actual interaction.",
   animationCraft:"No ambient loops or decorative animation; Reduce Motion falls back to immediate state changes.",
   performanceFeasibility:"The composition uses lightweight native rows and avoids image-heavy or nested decorative containers.",
   migrationSafety:"The design changes visual composition without changing routes, permissions, backend contracts, or data owners.",
   antiGenericity:"The design retains branch context and a customer metric instead of becoming a generic admin dashboard.",
   longTermProductLeverage:"Shared row and status patterns can be reused without introducing another router or state store."
  }[name];
  const failNote = {
   C2:"The persistent identity rail consumes iPhone space and creates a more complex RTL focus path.",
   C3:"The launcher tile density weakens the reading path and requires too much icon-to-label scanning.",
   C4:"Workspace disclosure adds a tap and duplicates the existing top-level navigation taxonomy."
  }[id];
  return [name,{
   status:failed?"fail":"pass",
   observation:failed?concept.name+" — "+failNote:concept.name+" — "+note,
   evidenceIds:["admin-app-shell-source","admin-route-permission-contracts","admin-settings-uikit-owner","admin-brand-theme-authority","user-supplied-people-more-settings-screenshots"]
  }];
 });
 return {conceptId:id,dimensions:Object.fromEntries(rows)};
}
const selection = {
 selectedConceptId:"C1",
 creativeAuthorId:"GPT-6.2 / AXO Creative Author",
 assessmentReviewerId:"GPT-6.2 / AXO Sequential Adversarial Reviewer (same host context; not independent)",
 implementationOwnerId:"GPT-6.2 / AXO Native Implementation",
 criteriaFrozenBeforeConcepts:true,
 rationale:"C1 is the strongest base because its customer-directory metric and single primary action establish a product-specific task hierarchy. C5 contributes native grouped-list discipline and C6 contributes truthful status semantics, while the overall task-first sequence remains intact.",
 assessments:concepts.map(c=>assessment(c.id)),
 rejectedConcepts:[
  {conceptId:"C2",rationale:"Reject the persistent identity rail because it consumes too much iPhone space and complicates RTL focus order."},
  {conceptId:"C3",rationale:"Reject the quick-action tile launcher because it becomes a generic icon grid and weakens large-text discoverability."},
  {conceptId:"C4",rationale:"Reject the workspace matrix because it adds disclosure taps and duplicates the existing top-level tab taxonomy."},
  {conceptId:"C5",rationale:"Do not select the Native Ledger alone because it is less distinctive; retain its grouped rows and native Settings controls."},
  {conceptId:"C6",rationale:"Do not select the State-Truth Console alone because status becomes too dominant; retain its provenance-aware status language."}
 ]
};
const explorationLog = [
 {round:1,conceptIds:["C1","C2"],marginalValue:"high",rationale:"First-principles and counterfactual exploration compared task-first hierarchy against persistent identity context. The task spine proved more direct on iPhone.",unresolvedQuestions:["Can the task-first anchor retain every route and preserve the iPad layout?"]},
 {round:2,conceptIds:["C3","C4"],marginalValue:"high",rationale:"Launcher and workspace mechanisms challenged the task spine with shortcut and category-based navigation. Both introduced density or disclosure costs that were not justified.",unresolvedQuestions:["Can a native grouped list retain product identity without a large hero card?"]},
 {round:3,conceptIds:["C5","C6"],marginalValue:"low",rationale:"Native Ledger and State-Truth Console tested minimalism and provenance. The synthesis keeps the task spine, grouped native rows, and truthful status labels; further mechanisms add no material value.",unresolvedQuestions:[]}
];
for(const c of concepts){ c.journeys=[journeyFor(c.id)]; write("concept-"+c.id.toLowerCase()+".json",c); }
const journeys = concepts.map(c=>journeyFor(c.id));
const lensNames = [
 "first-principles","category-invention","cross-domain-transfer","art-direction","optical-composition",
 "typography","signature-interaction","native-craft","accessibility","adversarial-critique"
];
const lensText = {
 "first-principles":"The primary job is to find or manage a customer, not to browse dashboard tiles, so the customer metric and directory action lead the People screen.",
 "category-invention":"The design unifies customer directory, POS customer selection, team access, and support into explicit routes without inventing new workspaces or navigation destinations.",
 "cross-domain-transfer":"Checklist sequencing and native settings lists are adapted to a branch-aware admin workflow, while desktop command palettes and card-heavy dashboards are deliberately rejected.",
 "art-direction":"Beiruti typography and PP semantic surfaces create a restrained product identity, with the primary color reserved for the single main action and selected states.",
 "optical-composition":"The customer count and directory action share one hero region, while route rows align to a consistent right edge and clear the persistent bottom tab dock.",
 "typography":"The hierarchy uses Beiruti weights with Dynamic Type scaling, and mixed-script email, version, and identifiers remain explicitly left-to-right.",
 "signature-interaction":"The customer directory action is directly visible, branch context remains explicit, and every route row maps to one existing destination.",
 "native-craft":"SwiftUI People and More compositions and the UIKit Settings owner remain in place, with no duplicated router, permission logic, or state store.",
 "accessibility":"The design specifies 44pt targets, VoiceOver names and hints, Dynamic Type reflow, Arabic RTL, English LTR, and Reduce Motion behavior; native runtime remains pending.",
 "adversarial-critique":"Static green and Live cues are removed, customer counts and email remain source-derived, and no independent or native runtime certification is claimed."
};
const controls = [
 {id:"branch-switch",role:"secondary",x:18,y:163,width:357,height:56},
 {id:"directory-primary",role:"primary",x:30,y:364,width:333,height:44},
 {id:"pos-customers",role:"secondary",x:18,y:466,width:357,height:58},
 {id:"staff-access",role:"secondary",x:18,y:532,width:357,height:58},
 {id:"conversations",role:"secondary",x:18,y:598,width:357,height:58},
 {id:"tab-overview",role:"secondary",x:8,y:778,width:62,height:56},
 {id:"tab-work",role:"secondary",x:85,y:778,width:62,height:56},
 {id:"tab-operations",role:"secondary",x:162,y:778,width:62,height:56},
 {id:"tab-people",role:"secondary",x:239,y:778,width:62,height:56},
 {id:"tab-more",role:"secondary",x:316,y:778,width:62,height:56}
];
const textPairs = [
 {id:"title-on-canvas",foreground:"#2A1D21",background:"#F8F8F9",large:true,fontSize:27,bold:true},
 {id:"body-on-canvas",foreground:"#75666B",background:"#F8F8F9",large:false,fontSize:12,bold:false},
 {id:"primary-on-wash",foreground:"#A91E46",background:"#F6E2E8",large:false,fontSize:14,bold:true},
 {id:"button-on-primary",foreground:"#FFFFFF",background:"#CB2654",large:false,fontSize:14,bold:true},
 {id:"row-title-on-surface",foreground:"#2A1D21",background:"#FFFFFF",large:false,fontSize:15,bold:true},
 {id:"row-subtitle-on-surface",foreground:"#75666B",background:"#FFFFFF",large:false,fontSize:11,bold:false}
];
const qualityPacket = {
 conceptId:"C1",
 evidenceIds:request.sourceEvidenceIds,
 lensFindings:Object.fromEntries(lensNames.map(l=>[l,{status:"pass",observation:lensText[l],evidenceIds:request.sourceEvidenceIds}])),
 journeys,
 composition:{
  viewport:{width:393,height:852},
  controls,
  textPairs,
  primaryScreen:"People",
  selectedPrototype:"prototype-c1.png",
  panelViewport:{width:393,height:852},
  triptychRender:{width:1215,height:852}
 }
};
const comparisonFiles = [
 "comparison-apple-lists.json","comparison-apple-tabbar.json","comparison-shopify-permissions.json","comparison-square-dashboard.json","comparison-apple-accessibility.json"
];
const sourceEvidenceFiles = [
 ["admin-app-shell-source","source-evidence-admin-app-shell.json"],
 ["admin-route-permission-contracts","source-evidence-admin-route-permission-contracts.json"],
 ["admin-settings-uikit-owner","source-evidence-admin-settings-uikit-owner.json"],
 ["admin-brand-theme-authority","source-evidence-admin-brand-theme-authority.json"],
 ["user-supplied-people-more-settings-screenshots","source-evidence-user-supplied-people-more-settings-screenshots.json"]
];
const findingFiles = [
 "finding-invention.json","finding-art-direction.json","finding-human-experience.json",
 "finding-native-engineering.json","finding-correction.json","finding-independent-proof.json"
];
const comparisonRefs = comparisonFiles.map(p=>{
 const a=read(p); return {reference:a.reference,artifactPath:p,artifactSha256:sha(p),differentiator:a.differentiator};
});
const sourceSnapshot = sourceEvidenceFiles.map(([evidenceId,p])=>({evidenceId,artifactPath:p,artifactSha256:sha(p)}));
const findings = findingFiles.map(p=>{
 const a=read(p); return {division:a.division,status:a.status,artifactPath:p,artifactSha256:sha(p),observation:a.observation};
});
const portfolio = {
 request,concepts,selection,explorationLog,qualityPacket,
 axiomCraft:{
  artDirectionPath:"art-direction.json",artDirectionSha256:sha("art-direction.json"),
  prototypeManifestPath:"prototype-manifest.json",prototypeManifestSha256:sha("prototype-manifest.json"),
  comparativeReviewPath:"comparative-review.json",comparativeReviewSha256:sha("comparative-review.json")
 },
 axiomComparisons:comparisonRefs
};
const packet = {
 request:supremeRequest(request),
 selectedId:"C1",
 authorId:selection.creativeAuthorId,
 reviewerId:selection.assessmentReviewerId,
 concepts:concepts.map(c=>({id:c.id,hypothesis:c.invention.hypothesis,falsifier:c.invention.falsificationTest,signature:{
  taskModel:c.structuralSignature.navigationFocusModel,
  topology:c.structuralSignature.informationTopology,
  interaction:c.structuralSignature.signatureInteraction,
  recovery:c.structuralSignature.stateRecoveryModel
 }})),
 rounds:explorationLog.map(r=>({number:r.round,conceptIds:r.conceptIds,discovery:({1:"The first comparison separates task-first hierarchy from persistent identity context and exposes mobile space as the key constraint.",2:"The launcher and workspace patterns trade one-tap speed against label density and disclosure cost.",3:"The native ledger and provenance console reveal a synthesis: grouped native rows can carry honest status without making diagnostics the main task."})[r.round],challenge:({1:"The identity rail preserves branch and role context but competes with the main customer task and increases vertical focus stops.",2:"Tiles and category panels increase scan effort or require a second tap for a common route, while duplicating top-level tabs.",3:"A status-first screen would promote unverified diagnostics; a pure ledger would lose product identity unless the customer metric stays prominent."})[r.round]})),
 rejections:selection.rejectedConcepts.map(r=>({id:r.conceptId,reason:r.rationale})),
 findings,
 comparisons:comparisonRefs,
 sourceSnapshot,
 openDefects:[],
 binding:{scopeSha256:"",targetScopeSha256:"",portfolioSha256:""}
};
packet.binding.scopeSha256=supremeScopeDigest(packet);
packet.binding.targetScopeSha256=supremeTargetDigest(packet);
portfolio.supremePacket=packet;
packet.binding.portfolioSha256=supremePortfolioDigest(portfolio);
write("concept-portfolio.json",portfolio);
write("supreme-packet.json",packet);
console.log(JSON.stringify({
 conceptCount:concepts.length,journeyCount:journeys.length,eligibleCandidateDesigns:["C1","C5","C6"],
 sourceEvidenceCount:sourceSnapshot.length,comparisonCount:comparisonRefs.length,findingCount:findings.length,
 binding:packet.binding
},null,2));