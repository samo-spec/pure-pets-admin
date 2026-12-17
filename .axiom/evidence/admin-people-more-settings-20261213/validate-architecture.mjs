import fs from "node:fs";
import crypto from "node:crypto";
import {validateNativeUXContract} from "/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/.codex/plugins/axiom/dist/core/native-ux-contract.mjs";
import {validateMotionContract} from "/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/.codex/plugins/axiom/dist/core/motion-contract.mjs";
import {planInventionImplementation} from "/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/.codex/plugins/axiom/dist/core/invention-engine.mjs";
import {planOrchestration,verifyOrchestrationCheckpoint} from "/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/.codex/plugins/axiom/dist/core/axiom-orchestration.mjs";
import {planSpecialists,reviewSpecialists} from "/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/.codex/plugins/axiom/dist/core/omega-specialists.mjs";
import {verifySupremeArtifacts} from "/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/.codex/plugins/axiom/dist/core/supreme-intelligence.mjs";
const root="/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/Pure Pets Admin/.axiom/evidence/admin-people-more-settings-20261213", admin="/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/Pure Pets Admin";
const read=p=>JSON.parse(fs.readFileSync(root+"/"+p,"utf8"));
const write=(p,v)=>fs.writeFileSync(root+"/"+p,JSON.stringify(v,null,2)+"\n");
const sha=p=>crypto.createHash("sha256").update(fs.readFileSync(root+"/"+p)).digest("hex");
const artifact=(role,p,candidateId)=>({role,path:p,sha256:sha(p),...(candidateId?{candidateId}:{})});
if(!fs.existsSync(root+"/synthesis-input.json")) await import(root+"/build-synthesis-input.mjs");
const synthesisInput=read("synthesis-input.json");
const implementationPlan=planInventionImplementation(synthesisInput);
write("implementation-plan.json",implementationPlan);
const nativeUX=validateNativeUXContract(read("native-ux-contract.json"));
write("native-ux-validation.json",nativeUX);
const motion=validateMotionContract(read("motion-contract.json"),{mode:"redesign"});
write("motion-validation.json",motion);
const specialistPlan=planSpecialists(read("mission-request.json"),{independentAgents:false});
const ids=["axiom","axiom-brand-steward","axiom-creative-director","axiom-motion-director","axiom-native-ux-intelligence","axiom-parity","axiom-proof","axiom-studio","axiom-visual-lab"];
const reviews=ids.map(id=>({...read("specialist-"+id+".json"),artifactPath:"specialist-"+id+".json",artifactSha256:sha("specialist-"+id+".json")}));
const specialist=reviewSpecialists(read("mission-request.json"),specialistPlan,reviews);
write("specialist-review-result.json",specialist);
const supreme=await verifySupremeArtifacts(read("supreme-packet.json"),root);
write("supreme-verification.json",supreme);
const request=read("mission-request.json"),host={independentAgents:false},plan=planOrchestration(request,host);
const records=[
 {phase:"inspect",planDigest:plan.planDigest,modelTier:"inspection",modelConfirmedByUser:true,artifacts:[artifact("source-snapshot","source-snapshot.json"),artifact("behavior-ledger","behavior-ledger.json")]},
 {phase:"context",planDigest:plan.planDigest,modelTier:"highest",modelConfirmedByUser:true,artifacts:[artifact("context-validation","context-validation.json"),artifact("acceptance-criteria","acceptance-criteria.json")]},
 {phase:"explore",planDigest:plan.planDigest,modelTier:"highest",modelConfirmedByUser:true,agentMode:"sequential",fallbackReason:"No independent agent dispatch is exposed by the connected host; all nine specialist perspectives and concept creation are sequential and are not claimed as independent.",artifacts:["c1","c2","c3","c4","c5","c6"].map(id=>artifact("concept","concept-"+id+".json",id.toUpperCase()))},
 {phase:"art-direction",planDigest:plan.planDigest,modelTier:"highest",modelConfirmedByUser:true,artifacts:[artifact("art-direction","art-direction.json")]},
 {phase:"prototype",planDigest:plan.planDigest,modelTier:"highest",modelConfirmedByUser:true,artifacts:["c1","c2","c3","c4","c5","c6"].map(id=>artifact("prototype","prototype-"+id+".png",id.toUpperCase()))},
 {phase:"competition",planDigest:plan.planDigest,modelTier:"highest",modelConfirmedByUser:true,agentMode:"sequential",fallbackReason:"Comparative review is performed by the current model against the frozen rubric and six actual same-viewport renders; no independent reviewer is available or claimed.",artifacts:[artifact("comparative-review","comparative-review.json")]},
 {phase:"synthesis",planDigest:plan.planDigest,modelTier:"highest",modelConfirmedByUser:true,artifacts:[artifact("design-spec","design-spec.json"),artifact("selection-record","selection-record.json")]},
 {phase:"architecture",planDigest:plan.planDigest,modelTier:"highest",modelConfirmedByUser:true,artifacts:[artifact("implementation-contract","implementation-contract.json"),artifact("native-ux-contract","native-ux-contract.json"),artifact("motion-contract","motion-contract.json"),artifact("implementation-plan","implementation-plan.json")]}
];
const checkpoint=verifyOrchestrationCheckpoint({request,host,evidenceRoot:root,planDigest:plan.planDigest,records,currentModelTier:"highest",modelConfirmedByUser:true});
write("orchestration-checkpoint-architecture.json",{records:records[7],result:checkpoint});
const report={implementationPlan,nativeUX,motion,specialist,supreme,checkpoint};
write("architecture-report.json",report);
console.log(JSON.stringify({
 implementationPlan:{valid:implementationPlan.valid,executionPolicy:implementationPlan.executionPolicy,stepCount:implementationPlan.steps?.length,implementationAuthorized:implementationPlan.implementationAuthorized},
 nativeUX:{structurallyReadyForStudio:nativeUX.structurallyReadyForStudio,blockingDomains:nativeUX.blockingDomains?.length,errors:nativeUX.errors?.length},
 motion:{valid:motion.valid,decision:motion.decision,errors:motion.errors?.length},
 specialist:{valid:specialist.valid,blocked:specialist.blockedSpecialists?.map(x=>x.specialistId)||[]},
 supreme:{valid:supreme.valid,artifactHashesVerified:supreme.artifactHashesVerified,targetCertified:supreme.targetCertified},
 checkpoint
},null,2));
