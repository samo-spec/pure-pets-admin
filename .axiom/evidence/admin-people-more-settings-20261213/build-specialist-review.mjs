import fs from "node:fs";
import crypto from "node:crypto";
import {planSpecialists,reviewSpecialists} from "/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/.codex/plugins/axiom/dist/core/omega-specialists.mjs";
const root="/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/Pure Pets Admin/.axiom/evidence/admin-people-more-settings-20261213";
const read=p=>JSON.parse(fs.readFileSync(root+"/"+p,"utf8"));
const sha=p=>crypto.createHash("sha256").update(fs.readFileSync(root+"/"+p)).digest("hex");
const request=read("mission-request.json");
const host={independentAgents:false};
const plan=planSpecialists(request,host);
const ids=["axiom","axiom-brand-steward","axiom-creative-director","axiom-motion-director","axiom-native-ux-intelligence","axiom-parity","axiom-proof","axiom-studio","axiom-visual-lab"];
const reviews=ids.map(id=>{
 const path="specialist-"+id+".json";
 const record=read(path);
 return {...record,artifactPath:path,artifactSha256:sha(path)};
});
const result=reviewSpecialists(request,plan,reviews);
fs.writeFileSync(root+"/specialist-review-result.json",JSON.stringify(result,null,2));
fs.writeFileSync(root+"/specialist-review-input.json",JSON.stringify({request,plan,reviews},null,2));
console.log(JSON.stringify(result,null,2));
