import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import sharp from '/Users/mohammedahmed/node_modules/sharp/lib/index.js';
const ROOT=path.dirname(fileURLToPath(import.meta.url));
const W=393,H=852,G=18,BOARD_W=W*2+G,BOARD_H=64+H*2+G+24;
const C={bg:'#F8F8F9',surface:'#FFFFFF',raised:'#FFFDFC',control:'#F7F1ED',primary:'#CB2654',pressed:'#A91E46',wash:'#F6E2E8',text:'#2A1D21',secondary:'#75666B',tertiary:'#9B8F94',border:'#EEDDE3',divider:'#E6DADD',success:'#249A50',warning:'#B57B38',blue:'#4C789E',purple:'#8666B6',teal:'#3A8D92'};
const esc=v=>String(v).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;');
const rect=(x,y,w,h,fill,r=0,stroke='none',sw=0)=>`<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}" fill="${fill}" stroke="${stroke}" stroke-width="${sw}"/>`;
const line=(x1,y1,x2,y2,color=C.divider,sw=1)=>`<path d="M${x1} ${y1} L${x2} ${y2}" fill="none" stroke="${color}" stroke-width="${sw}" stroke-linecap="round"/>`;
const circle=(cx,cy,r,fill,stroke='none',sw=0)=>`<circle cx="${cx}" cy="${cy}" r="${r}" fill="${fill}" stroke="${stroke}" stroke-width="${sw}"/>`;
function tx(x,y,value,size=15,color=C.text,weight=500,anchor='start',dir='rtl'){
 return `<text x="${x}" y="${y}" text-anchor="${anchor}" direction="${dir}" unicode-bidi="plaintext" font-family="Beiruti" font-size="${size}" font-weight="${weight}" fill="${color}">${esc(value)}</text>`;
}
function icon(kind,x,y,color=C.secondary,s=1){
 const p=(d,sw=1.8)=>`<path d="${d}" fill="none" stroke="${color}" stroke-width="${sw}" stroke-linecap="round" stroke-linejoin="round"/>`;
 const c=(cx,cy,r)=>circle(cx,cy,r,'none',color,1.8);
 let b='';
 if(kind==='branch') b=p('M3 20 V5 H19 V20 M1 20 H21 M7 8 H9 M13 8 H15 M7 12 H9 M13 12 H15 M10 20 V16 H13 V20');
 else if(kind==='users') b=c(7,7,3)+c(16,8,3)+p('M1.5 20 C2 14 12 14 12.5 20')+p('M12 20 C12.5 15 20 14.5 21 20');
 else if(kind==='person') b=c(11,7,4)+p('M3 21 C3 15 19 15 19 21');
 else if(kind==='chat') b=p('M3 4.5 H19 A2 2 0 0 1 21 6.5 V15 A2 2 0 0 1 19 17 H9 L4 21 V17 H3 A2 2 0 0 1 1 15 V6.5 A2 2 0 0 1 3 4.5 Z');
 else if(kind==='pos') b=p('M2 5 H20 L18 15 H5 Z M6 5 L8 2 M16 5 L14 2 M8 19 A1 1 0 1 0 8 21 A1 1 0 0 0 8 19 M17 19 A1 1 0 1 0 17 21 A1 1 0 0 0 17 19');
 else if(kind==='barcode') b=p('M3 4 V18 M6 4 V18 M9 4 V18 M13 4 V18 M16 4 V18 M20 4 V18 M1 7 V3 H5 M16 3 H22 V7 M1 15 V20 H5 M18 20 H22 V15');
 else if(kind==='box') b=p('M3 7 L11 2 L20 7 V17 L11 22 L3 17 Z M3 7 L11 12 L20 7 M11 12 V22');
 else if(kind==='truck') b=p('M2 5 H14 V16 H2 Z M14 9 H18 L22 14 V16 H14 Z M6 18 A2 2 0 1 0 6 22 A2 2 0 0 0 6 18 M18 18 A2 2 0 1 0 18 22 A2 2 0 0 0 18 18');
 else if(kind==='wallet') b=p('M3 5 H18 A2 2 0 0 1 20 7 V18 A2 2 0 0 1 18 20 H3 A2 2 0 0 1 1 18 V7 A2 2 0 0 1 3 5 Z M1.5 9 H20')+circle(15.5,14,1.1,color);
 else if(kind==='shield') b=p('M11 1.5 L20 5 V11 C20 16 16 19.5 11 22 C6 19.5 2 16 2 11 V5 Z M7.5 11.5 L10 14 L15.5 8.5');
 else if(kind==='bell') b=p('M4 16 H18 L16.5 13 V9 A5.5 5.5 0 0 0 5.5 9 V13 Z M9 19 C9.5 21 12.5 21 13 19');
 else if(kind==='gear') b=c(11,11,4)+p('M11 1 V4 M11 18 V21 M1 11 H4 M18 11 H21 M4 4 L6 6 M16 16 L18 18 M18 4 L16 6 M6 16 L4 18',1.6);
 else if(kind==='audit') b=p('M5 2 H15 L20 7 V21 H5 Z M15 2 V7 H20 M8 11 H16 M8 15 H14')+c(17,17,3);
 else if(kind==='care') b=p('M11 2 V20 M2 11 H20 M4 4 L18 18 M18 4 L4 18');
 else if(kind==='catalog') b=p('M3 3 H9 V9 H3 Z M13 3 H19 V9 H13 Z M3 13 H9 V19 H3 Z M13 13 H19 V19 H13 Z');
 else if(kind==='search') b=c(9,9,6)+p('M13.5 13.5 L20 20');
 else if(kind==='history') b=p('M3 11 A8 8 0 1 1 5 17 M3 4 V11 H10 M11 6 V11 L15 13');
 else if(kind==='settings') b=p('M3 6 H21 M3 12 H21 M3 18 H21')+c(8,6,2)+c(15,12,2)+c(10,18,2);
 else if(kind==='arrow') b=p('M4 12 H20 M14 6 L20 12 L14 18');
 else b=c(11,11,7);
 return `<g transform="translate(${x} ${y}) scale(${s})">${b}</g>`;
}
function statusBar(){
 return tx(24,30,'2:04',17,'#171317',700,'start','ltr')+
 '<g transform="translate(300 14)" fill="#171317"><rect x="0" y="7" width="3" height="10" rx="1"/><rect x="5" y="4" width="3" height="13" rx="1"/><rect x="10" y="2" width="3" height="15" rx="1"/><rect x="15" y="0" width="3" height="17" rx="1"/></g>'+
 '<path d="M333 22 Q344 12 355 22 M337 26 Q344 19 351 26 M342 30 Q344 28 346 30" fill="none" stroke="#171317" stroke-width="2" stroke-linecap="round"/>'+
 rect(362,15,25,14,'none',4,'#171317',1.3)+rect(364,17,19,10,'#171317',2)+rect(388,19,2,5,'#171317',1);
}
const tabs=[['overview','نظرة عامة',39,'catalog'],['work','العمل',116,'pos'],['ops','العمليات',196,'settings'],['people','الأشخاص',276,'users'],['more','المزيد',354,'gear']];
function dock(selected){let s=rect(0,770,W,82,C.surface,0)+line(0,770,W,770,C.border,1);for(const [id,label,x,k] of tabs){const active=id===selected;if(active)s+=rect(x-31,778,62,56,C.wash,17);const col=active?C.primary:C.secondary;s+=icon(k,x-10,785,col,.85)+tx(x,835,label,11,active?C.text:C.secondary,active?700:500,'middle');}return s;}
function branch(y=148,integrated=false){
 if(integrated) return tx(369,y+2,'الفرع النشط',10,C.secondary,500)+tx(369,y+26,'أم العمد',17,C.text,700)+tx(286,y+26,'#AMD',11,C.secondary,500,'end','ltr')+circle(38,y+14,16,C.wash)+icon('branch',28,y+4,C.primary,.85)+tx(62,y+20,'تبديل',10,C.primary,700,'start');
 return rect(18,y,W-36,54,C.surface,16,C.border,.8)+rect(29,y+7,40,40,C.wash,12)+icon('branch',39,y+16,C.primary,.9)+tx(352,y+22,'أم العمد',15,C.text,700)+tx(352,y+40,'#AMD',10,C.secondary,500)+icon('arrow',42,y+17,C.primary,.85);
}
function shell(key,variant){
 const titles={people:['الأشخاص','سجلات العملاء ووصول الفريق والمحادثات'],work:['العمل','البيع والتنفيذ والمخزون والمدفوعات'],ops:['العمليات','اللوجستيات والمزودون والرعاية والحوكمة'],more:['المزيد','هوية المسؤول وإدارة النظام والاتصالات']};
 const selected={people:'people',work:'work',ops:'ops',more:'more'}[key];
 const [title,subtitle]=titles[key];
 let s=rect(0,0,W,H,C.bg,28)+statusBar();
 s+=tx(369,75,'PURE PETS  •  OPERATIONS',10,C.primary,700,'end','ltr');
 s+=tx(369,111,title,27,C.text,700)+tx(369,134,subtitle,12,C.secondary,400);
 if(variant==='C5') s+=branch(147,true); else s+=branch(147,false);
 return s;
}
function section(y,title,meta=''){
 let s=tx(369,y,title,15,C.text,700); if(meta)s+=tx(369,y+18,meta,10,C.secondary,400); return s;
}
function row(y,title,sub,kind='box',height=57,accent=false){
 let s=rect(18,y,W-36,height,C.surface,14,accent?C.wash:C.border,.7);
 s+=icon(kind,335,y+(height-22)/2,C.secondary,.88);
 s+=tx(310,y+24,title,14,C.text,700);
 if(sub)s+=tx(310,y+42,sub,10,C.secondary,400);
 s+=tx(47,y+height/2+5,'‹',22,C.tertiary,400,'middle','ltr'); return s;
}
function action(y,label,kind='arrow',height=54){
 let s=rect(18,y,W-36,height,C.primary,15);
 s+=icon(kind,335,y+(height-22)/2,'#FFFFFF',.9);
 s+=tx(310,y+height/2+5,label,15,'#FFFFFF',700);
 s+=tx(45,y+height/2+6,'←',19,'#FFFFFF',600,'middle','ltr'); return s;
}
function metric(y,title,description){
 let s=rect(18,y,W-36,102,C.surface,17,C.border,.8);
 s+=tx(351,y+28,title,13,C.secondary,500);
 s+=tx(351,y+68,'—',31,C.text,700);
 s+=tx(300,y+67,description,11,C.secondary,400);
 s+=tx(300,y+83,'بانتظار بيانات المصدر',9,C.secondary,400);s+=tx(48,y+65,'⌁',22,C.tertiary,500,'middle','ltr'); return s;
}
function identity(y){
 let s=rect(18,y,W-36,100,C.surface,18,C.border,.8)+rect(303,y+16,62,62,C.primary,17)+tx(334,y+56,'PP',22,'#FFFFFF',700,'middle','ltr')+tx(286,y+39,'Pure Pets',19,C.text,700,'end','ltr')+tx(286,y+64,'System Owner',12,C.secondary,400,'end','ltr')+line(36,y+83,286,y+83,C.divider,.7);return s;
}
function taskSpine(key,variant='C1'){
 let s=''; const y=218;
 if(key==='people'){
  s+=metric(y,'عدد الحسابات','حساب مسجل')+action(y+112,'استعراض دليل العملاء','search',52)+section(y+190,'إدارة الأشخاص','المسارات المتاحة حسب صلاحيتك')+row(y+210,'إدارة العملاء','اختيار أو إنشاء عميل','person')+row(y+272,'إدارة وصول الفريق','الرتب والمستويات والصلاحيات','shield')+row(y+334,'المحادثات','خدمة العملاء والدعم','chat');
 }else if(key==='work'){
  s+=rect(18,y,W-36,168,C.surface,18,C.border,.8)+icon('pos',331,y+19,C.primary,1.05)+tx(306,y+37,'نقطة البيع السريعة',18,C.text,700)+tx(306,y+58,'إصدار فاتورة مباشرة ومسح الباركود',11,C.secondary,400)+action(y+81,'بدء البيع الآن','barcode',61)+section(y+187,'التنفيذ والمبيعات')+row(y+207,'طلبات التنفيذ','متابعة تجهيز وتسليم الطلبات','box')+row(y+269,'سجل المبيعات','الإيصالات والاسترجاع والإلغاء','history')+section(y+346,'المدفوعات')+row(y+366,'إدارة المدفوعات','التحصيل وتسوية العمليات','wallet')+row(y+428,'أساسيات الدفع','إعدادات بوابات الدفع','settings')+section(y+505,'المخزون والمنتجات')+row(y+525,'إدارة المخزون','الإكسسوارات والطعام والحيوانات والصيدلية','catalog');
 }else if(key==='ops'){
  s+=rect(18,y,W-36,156,C.surface,18,C.border,.8)+icon('truck',331,y+18,C.primary,1.05)+tx(306,y+36,'إدارة التوصيل واللوجستيات',17,C.text,700)+tx(306,y+58,'مسارات الشحن ومتابعة تسليم الطلبات',11,C.secondary,400)+action(y+83,'دخول مركز التوصيل الميداني','arrow',54)+section(y+177,'الشركاء والمزودون')+row(y+197,'طلبات انضمام المزودين','مراجعة المتاجر والعيادات','users')+row(y+259,'باقات وميزات الشركاء','الاشتراكات ومصفوفة الميزات','catalog')+section(y+335,'الرعاية والخدمات')+row(y+355,'العيادات والأطباء','شبكة الأطباء والعيادات','care')+row(y+417,'الفندقة والخدمات','الإقامة والعناية الميدانية','box')+section(y+493,'الفروع والمنصة')+row(y+513,'الفروع والوكلاء','الشبكة الميدانية والتمثيل','branch');
 }else{
  s+=identity(y)+action(y+111,'إعدادات النظام والتطبيق','gear',57)+section(y+245,'التواصل والإشعارات')+row(y+265,'إرسال إشعار فوري','صياغة وإرسال Push','bell')+row(y+327,'صندوق الإشعارات','سجل التنبيهات','bell')+section(y+403,'المالية والرقابة')+row(y+423,'المحاسبة والتقارير','التسويات والدفتر المالي','wallet')+row(y+485,'سجل التدقيق','العمليات الإدارية والأمان','audit')+section(y+561,'الكتالوج والمحتوى')+row(y+581,'التصنيفات والإعلانات','الأنواع والبانرات والقوائم','catalog');
 }
 return s;
}
function lifecycle(key){
 let s=''; const stages={people:[['01','العملاء','دليل العملاء وإدارة ملفاتهم','users'],['02','إدارة العملاء','اختيار العميل أو إنشاء سجل','person'],['03','الفريق','الرتب والصلاحيات','shield'],['04','الدعم','المحادثات وخدمة العملاء','chat']],work:[['01','البيع','نقطة البيع ومسح الباركود','pos'],['02','التنفيذ','تجهيز الطلبات والتسليم','box'],['03','التحصيل','المدفوعات والاسترجاع','wallet'],['04','المخزون','المنتجات والفئات','catalog']],ops:[['01','التوصيل','الأسطول ومركز التوزيع','truck'],['02','المزودون','الانضمام والباقات والميزات','users'],['03','الرعاية','العيادات والفندقة والخدمات','care'],['04','الشبكة','الفروع والوكلاء','branch'],['05','المنصة','الرقابة والمجتمع والتحكم','shield']],more:[['01','التواصل','البث والإشعارات','bell'],['02','المالية','المحاسبة والتسويات','wallet'],['03','التدقيق','سجل العمليات والأمان','audit'],['04','المحتوى','التصنيفات والبانرات والإعلانات','catalog'],['05','الإعدادات','النظام واللغة والجلسة','gear']]};
 const items=stages[key]; s+=section(226,'مسار العمل','تسلسل مقترح للمسارات، وليس حالة تنفيذ');
 let y=260; s+=line(344,y+10,344,y+items.length*91-25,C.border,2);
 items.forEach((it,i)=>{const active=i===0;s+=circle(344,y+19,13,active?C.primary:C.surface,active?C.primary:C.border,1.2)+tx(344,y+23,it[0],9,active?'#FFFFFF':C.secondary,700,'middle','ltr');s+=rect(18,y,W-36,76,C.surface,15,active?C.primary:C.border,active?1.1:.7)+icon(it[3],318,y+17,active?C.primary:C.secondary,.88)+tx(293,y+29,it[1],15,C.text,700)+tx(293,y+50,it[2],10,C.secondary,400)+tx(48,y+43,'‹',21,C.tertiary,400,'middle','ltr');y+=88;});
 return s;
}
function exceptionFirst(key){
 let s=rect(18,218,W-36,54,C.surface,14,C.border,.8)+circle(343,245,5,C.warning)+tx(321,242,'حالة مركز العمليات',12,C.text,700)+tx(321,260,'جاري التحقق من البيانات',10,C.secondary,400)+tx(47,250,'…',18,C.tertiary,700,'middle','ltr');
 if(key==='people')s+=metric(286,'عدد الحسابات','حساب مسجل')+action(398,'استعراض دليل العملاء','search')+section(475,'إدارة الأشخاص')+row(495,'إدارة العملاء','ملفات الحسابات','person')+row(557,'الفريق والدعم','الوصول والمحادثات','users');
 if(key==='work')s+=rect(18,286,W-36,150,C.surface,18,C.border,.8)+icon('pos',331,304,C.primary,1)+tx(306,322,'نقطة البيع السريعة',18,C.text,700)+tx(306,344,'إصدار فاتورة مباشرة',11,C.secondary,400)+action(365,'بدء البيع الآن','barcode',55)+section(454,'التنفيذ والمبيعات')+row(474,'طلبات التنفيذ','تجهيز وتسليم الطلبات','box')+row(536,'سجل المبيعات','الإيصالات والاسترجاع','history')+section(612,'المدفوعات والمخزون');
 if(key==='ops')s+=rect(18,286,W-36,132,C.surface,18,C.border,.8)+icon('truck',331,304,C.primary,1)+tx(306,322,'مركز التوصيل',18,C.text,700)+tx(306,344,'إدارة الأسطول والطلبات',11,C.secondary,400)+action(359,'دخول مركز التوصيل','arrow',50)+section(438,'المزودون والرعاية')+row(458,'الشركاء والمزودون','الطلبات والباقات','users')+row(520,'الرعاية والخدمات','العيادات والفندقة','care')+section(596,'الفروع والمنصة');
 if(key==='more')s+=identity(286)+action(397,'إعدادات النظام والتطبيق','gear')+section(472,'التواصل والحوكمة')+row(492,'الإشعارات والبث','الإرسال والصندوق والإعدادات','bell')+row(554,'المحاسبة والتدقيق','التسويات وسجل الأمان','audit')+section(630,'الكتالوج والمحتوى');
 return s;
}
function atlas(key){
 const groups={people:[['دليل العملاء','users'],['إدارة العملاء','person'],['وصول الفريق','shield'],['المحادثات','chat']],work:[['نقطة البيع','pos'],['طلبات التنفيذ','box'],['سجل المبيعات','history'],['المدفوعات','wallet'],['المخزون','catalog'],['أساسيات الدفع','settings']],ops:[['التوصيل','truck'],['المزودون','users'],['الرعاية','care'],['الفروع','branch'],['حوكمة المنصة','shield'],['المجتمع والتبني','person']],more:[['الملف الشخصي','person'],['إعدادات النظام','gear'],['البث والإشعارات','bell'],['المحاسبة','wallet'],['التدقيق','audit'],['الكتالوج','catalog']]};
 let s=section(225,'مساحات التحكم','اختر المجال ثم افتح الإجراء المطلوب'); const items=groups[key]; let y=250; const cols=2; items.forEach((it,i)=>{const col=i%cols,rowN=Math.floor(i/cols),x=18+col*181,yy=y+rowN*112;s+=rect(x,yy,174,98,C.surface,16,C.border,.8)+icon(it[1],x+142,yy+16,C.primary,.95)+tx(x+158,yy+65,it[0],14,C.text,700)+tx(x+158,yy+83,'فتح المجال',10,C.secondary,400);}); return s;
}
function branchLens(key){
 let s='';
 if(key==='more') s+=rect(18,218,W-36,58,C.surface,16,C.border,.8)+icon('person',337,236,C.primary,.9)+tx(310,244,'إدارة النظام بالكامل',14,C.text,700)+tx(310,261,'نطاق عام • ليس مرتبطاً بفرع',10,C.secondary,400);
 if(key==='people')s+=metric(218,'عدد الحسابات','حساب مسجل')+action(400,'استعراض دليل العملاء','search')+section(477,'إدارة الأشخاص')+row(497,'إدارة العملاء','اختيار أو إنشاء عميل','person')+row(559,'وصول الفريق','الرتب والصلاحيات','shield')+row(621,'المحادثات','خدمة العملاء','chat');
 if(key==='work')s+=rect(18,218,W-36,162,C.surface,18,C.border,.8)+icon('pos',331,236,C.primary,1)+tx(306,255,'نقطة البيع السريعة',18,C.text,700)+tx(306,277,'فاتورة جديدة ضمن الفرع النشط',11,C.secondary,400)+action(298,'بدء البيع الآن','barcode',57)+section(380,'التنفيذ والمدفوعات')+row(400,'طلبات التنفيذ','الطلبات ضمن الفرع','box')+row(462,'سجل المبيعات','الإيصالات والاسترجاع','history')+section(538,'المخزون');
 if(key==='ops')s+=rect(18,218,W-36,146,C.surface,18,C.border,.8)+icon('truck',331,236,C.primary,1)+tx(306,254,'التوصيل الميداني',18,C.text,700)+tx(306,276,'عمليات الفرع وشبكة الخدمة',11,C.secondary,400)+action(288,'دخول مركز التوصيل','arrow',55)+section(370,'الشركاء والرعاية')+row(390,'المزودون','الطلبات والباقات','users')+row(452,'الرعاية والخدمات','العيادات والفندقة','care')+section(528,'الفروع والمنصة');
 if(key==='more')s+=identity(218)+action(329,'إعدادات النظام والتطبيق','gear')+section(404,'التواصل والحوكمة')+row(424,'الإشعارات والبث','الإرسال والصندوق','bell')+row(486,'المحاسبة والتدقيق','المالية وسجل الأمان','audit')+section(562,'الكتالوج');
 return s;
}
function splitPhone(key){
 let s='';
 const chips=(labels,y)=>{let x=375;labels.forEach((label,i)=>{const w=Math.min(92,34+label.length*7);x-=w;s+=rect(x,y,w,32,i===0?C.wash:C.surface,11,i===0?C.primary:C.border,i===0?1:.7)+tx(x+w-8,y+21,label,10,i===0?C.primary:C.secondary,600);x-=6;});};
 if(key==='people'){
  s+=metric(218,'عدد الحسابات','حساب مسجل')+action(330,'استعراض دليل العملاء','search')+section(408,'إدارة الأشخاص','اختر مجموعة لعرض مساراتها') ;
  chips(['العملاء','الفريق','الدعم'],428);
  s+=row(470,'إدارة العملاء','اختيار أو إنشاء عميل','person')+row(532,'وصول الفريق','الرتب والصلاحيات','shield');
 }
 if(key==='work'){
  s+=rect(18,218,W-36,164,C.surface,18,C.border,.8)+icon('pos',331,236,C.primary,1)+tx(306,255,'نقطة البيع السريعة',18,C.text,700)+tx(306,277,'فاتورة جديدة ومسح الباركود',11,C.secondary,400)+action(300,'بدء البيع الآن','barcode',59)+section(402,'مسارات العمل','انتقل بين مجموعات البيع والتنفيذ') ;
  chips(['التنفيذ','المدفوعات','المخزون'],422);
  s+=row(464,'طلبات التنفيذ','التجهيز والتسليم','box')+row(526,'سجل المبيعات','الإيصالات والاسترجاع','history');
 }
 if(key==='ops'){
  s+=rect(18,218,W-36,146,C.surface,18,C.border,.8)+icon('truck',331,236,C.primary,1)+tx(306,254,'إدارة التوصيل',18,C.text,700)+tx(306,276,'الأسطول والطلبات الميدانية',11,C.secondary,400)+action(288,'دخول مركز التوصيل','arrow',55)+section(386,'باقي العمليات','اختر مجالاً لعرض أدواته') ;
  chips(['التوصيل','الشركاء','الرعاية','الشبكة'],406);
  s+=row(448,'المزودون والرعاية','طلبات الانضمام والعيادات','users')+row(510,'الفروع والمنصة','الشبكة والحوكمة','branch');
 }
 if(key==='more'){
  s+=identity(218)+action(329,'إعدادات النظام والتطبيق','gear')+section(404,'الإدارة العامة','اختر مجموعة لعرض أدواتها');
  chips(['الحساب','التواصل','المالية','الكتالوج'],424);
  s+=row(466,'الإشعارات والبث','الإرسال والصندوق والإعدادات','bell')+row(528,'المحاسبة والتدقيق','المالية وسجل الأمان','audit');
 }
 return s;
}
function screen(key,variant){
 let s=shell(key,variant);
 if(variant==='C2')s+=lifecycle(key);
 else if(variant==='C3')s+=exceptionFirst(key);
 else if(variant==='C4')s+=atlas(key);
 else if(variant==='C5')s+=branchLens(key);
 else if(variant==='C6')s+=splitPhone(key);
 else s+=taskSpine(key,variant);
 s+=dock({people:'people',work:'work',ops:'ops',more:'more'}[key]);
 return `<svg xmlns="http://www.w3.org/2000/svg" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}">${s}</svg>`;
}
const names={C1:'Task Spine',C2:'Lifecycle Conveyor',C3:'Exception-First Radar',C4:'Capability Atlas',C5:'Branch Lens',C6:'Adaptive Split Workbench'};
const keys=['people','work','ops','more'];
for(const v of Object.keys(names)){
 const pieces=keys.map(k=>screen(k,v));
 const board=`<svg xmlns="http://www.w3.org/2000/svg" width="${BOARD_W}" height="${BOARD_H}" viewBox="0 0 ${BOARD_W} ${BOARD_H}">${rect(0,0,BOARD_W,BOARD_H,'#EEE9EC',0)}${tx(BOARD_W-20,29,`${v}  •  ${names[v]}`,20,C.text,700,'end','ltr')}${tx(BOARD_W-20,48,'FOUR WORKSPACES  /  iPHONE 393 × 852',10,C.secondary,500,'end','ltr')}${pieces.map((p,i)=>`<g transform="translate(${(i%2)*(W+G)} ${64+Math.floor(i/2)*(H+G)})">${p.replace(/^<svg[^>]*>/,'').replace(/<\/svg>$/,'')}</g>`).join('')}</svg>`;
 const out=path.join(ROOT,`prototype-${v.toLowerCase()}.png`);
 await sharp(Buffer.from(board)).png().toFile(out);
 console.log(v,out);
}
// iPad landscape companion for C6: route index + task pane, 1024 x 768.
const IW=1024,IH=768;
function ipadScreen(key){
 const IW=1024,IH=768;const titles={people:'الأشخاص',work:'العمل',ops:'العمليات',more:'المزيد'};const groups={people:['دليل العملاء','إدارة العملاء','وصول الفريق','المحادثات'],work:['نقطة البيع','طلبات التنفيذ','سجل المبيعات','المدفوعات','المخزون'],ops:['التوصيل','المزودون','الرعاية والخدمات','الفروع والوكلاء','حوكمة المنصة'],more:['الملف الشخصي','الإشعارات والبث','المحاسبة والتدقيق','الكتالوج','إعدادات النظام']};
 const rtl=(x,y,t,size=14,color=C.text,weight=500)=>tx(x,y,t,size,color,weight,'start','rtl');
 const irect=(x,y,w,h,fill=C.surface,stroke=C.border)=>rect(x,y,w,h,fill,14,stroke,.8);
 const iaction=(x,y,w,label,kind='arrow',h=58)=>{let q=rect(x,y,w,h,C.primary,15)+icon(kind,x+w-35,y+(h-22)/2,'#FFFFFF',.9)+rtl(x+w-66,y+h/2+5,label,15,'#FFFFFF',700)+tx(x+30,y+h/2+6,'←',19,'#FFFFFF',600,'middle','ltr');return q;};
 const irow=(x,y,w,title,sub,kind='box',h=60)=>{let q=irect(x,y,w,h)+icon(kind,x+w-32,y+(h-22)/2,C.secondary,.86)+rtl(x+w-58,y+25,title,14,C.text,700);if(sub)q+=rtl(x+w-58,y+44,sub,10,C.secondary,400);q+=tx(x+25,y+h/2+5,'‹',20,C.tertiary,400,'middle','ltr');return q;};
 const isection=(x,y,w,title)=>rtl(x+w-8,y,title,15,C.text,700);
 const idxX=752,idxW=250,mainX=22,mainW=712;
 let z=rect(0,0,IW,IH,C.bg,24)+tx(28,30,'2:04',15,C.text,700,'start','ltr')+rtl(990,82,titles[key],28,C.text,700)+tx(990,107,'PURE PETS  •  OPERATIONS',10,C.primary,700,'end','ltr');
 z+=irect(22,126,980,50)+icon('branch',956,140,C.primary,.8)+rtl(925,157,'أم العمد',15,C.text,700)+tx(840,157,'#AMD',11,C.secondary,500,'end','ltr')+rtl(70,157,'تبديل الفرع',12,C.primary,700);
 // RTL: capability index is the leading (right) pane; the task canvas sits to its left.
 z+=irect(idxX,194,idxW,520)+rtl(982,222,'فهرس المساحة',16,C.text,700);
 let iy=242;groups[key].forEach((g,i)=>{const active=i===0;z+=rect(idxX+12,iy,idxW-24,48,active?C.wash:C.surface,12,active?C.primary:C.border,active?1:.6)+rtl(idxX+idxW-24,iy+30,g,13,active?C.primary:C.text,active?700:500)+tx(idxX+28,iy+30,'›',20,C.tertiary,500,'middle','ltr');iy+=56;});
 z+=irect(mainX,194,mainW,520);
 if(key==='people'){z+=irect(mainX+18,214,mainW-36,102)+rtl(mainX+mainW-42,244,'عدد الحسابات',13,C.secondary,500)+rtl(mainX+mainW-42,290,'—',34,C.text,700)+rtl(mainX+mainW-190,287,'بانتظار بيانات المصدر',10,C.secondary,400)+iaction(mainX+18,332,mainW-36,'استعراض دليل العملاء','search',58)+isection(mainX+18,410,mainW-36,'إدارة الأشخاص')+irow(mainX+18,430,mainW-36,'إدارة العملاء','اختيار أو إنشاء عميل','person')+irow(mainX+18,496,mainW-36,'إدارة وصول الفريق','الرتب والمستويات والصلاحيات','shield')+irow(mainX+18,562,mainW-36,'المحادثات','خدمة العملاء والدعم','chat');}
 if(key==='work'){z+=irect(mainX+18,214,mainW-36,142)+icon('pos',mainX+mainW-55,232,C.primary,1)+rtl(mainX+mainW-82,252,'نقطة البيع السريعة',21,C.text,700)+rtl(mainX+mainW-82,274,'إصدار فاتورة مباشرة ومسح الباركود',12,C.secondary,400)+iaction(mainX+18,292,mainW-36,'بدء البيع الآن','barcode',58)+isection(mainX+18,376,mainW-36,'التنفيذ والمبيعات')+irow(mainX+18,396,mainW-36,'طلبات التنفيذ','تجهيز وتسليم الطلبات','box')+irow(mainX+18,462,mainW-36,'سجل المبيعات','الإيصالات والاسترجاع والإلغاء','history')+isection(mainX+18,542,mainW-36,'المدفوعات والمخزون')+irow(mainX+18,562,mainW-36,'إدارة المدفوعات','التحصيل والتسويات','wallet');}
 if(key==='ops'){z+=irect(mainX+18,214,mainW-36,142)+icon('truck',mainX+mainW-55,232,C.primary,1)+rtl(mainX+mainW-82,252,'إدارة التوصيل واللوجستيات',21,C.text,700)+rtl(mainX+mainW-82,274,'مسارات الشحن ومتابعة تسليم الطلبات',12,C.secondary,400)+iaction(mainX+18,292,mainW-36,'دخول مركز التوصيل الميداني','arrow',58)+isection(mainX+18,376,mainW-36,'الشركاء والرعاية')+irow(mainX+18,396,mainW-36,'طلبات انضمام المزودين','مراجعة المتاجر والعيادات','users')+irow(mainX+18,462,mainW-36,'العيادات والفندقة','شبكة الرعاية والخدمات','care')+isection(mainX+18,542,mainW-36,'الفروع والمنصة')+irow(mainX+18,562,mainW-36,'الفروع والوكلاء','الشبكة الميدانية','branch');}
 if(key==='more'){z+=irect(mainX+18,214,mainW-36,100)+rect(mainX+mainW-104,230,64,64,C.primary,17)+tx(mainX+mainW-72,270,'PP',22,'#FFFFFF',700,'middle','ltr')+tx(mainX+mainW-128,254,'Pure Pets',20,C.text,700,'end','ltr')+tx(mainX+mainW-128,278,'System Owner',12,C.secondary,400,'end','ltr')+iaction(mainX+18,330,mainW-36,'إعدادات النظام والتطبيق','gear',58)+isection(mainX+18,412,mainW-36,'التواصل والحوكمة')+irow(mainX+18,432,mainW-36,'الإشعارات والبث','الإرسال والصندوق والإعدادات','bell')+irow(mainX+18,498,mainW-36,'المحاسبة والتدقيق','المالية وسجل الأمان','audit')+isection(mainX+18,578,mainW-36,'الكتالوج والمحتوى')+irow(mainX+18,598,mainW-36,'التصنيفات والإعلانات','الأنواع والبانرات والقوائم','catalog');}
 z+=rect(0,728,IW,40,C.surface,0)+line(0,728,IW,728,C.border,.8);
 const tabLabels=['نظرة عامة','العمل','العمليات','الأشخاص','المزيد'];for(let i=0;i<5;i++){const x=IW-95-i*205;rtl(x,754,tabLabels[i],11,C.secondary,500);}
 return `<svg xmlns="http://www.w3.org/2000/svg" width="${IW}" height="${IH}" viewBox="0 0 ${IW} ${IH}">${z}</svg>`;
}
function ipadPortraitScreen(key){
 const IW=768,IH=1024;const titles={people:'الأشخاص',work:'العمل',ops:'العمليات',more:'المزيد'};const groups={people:['العملاء','الفريق','الدعم'],work:['البيع','التنفيذ','المدفوعات','المخزون'],ops:['التوصيل','المزودون','الرعاية','الفروع','المنصة'],more:['الحساب','التواصل','المالية','الكتالوج','الإعدادات']};
 const rtl=(x,y,t,size=13,color=C.text,weight=500)=>tx(x,y,t,size,color,weight,'start','rtl');
 const box=(x,y,w,h,fill=C.surface)=>rect(x,y,w,h,fill,13,C.border,.7);
 const action=(x,y,w,label,kind='arrow',h=54)=>box(x,y,w,h,C.primary)+icon(kind,x+w-30,y+(h-22)/2,'#FFFFFF',.85)+rtl(x+w-56,y+h/2+5,label,13,'#FFFFFF',700);
 const row=(x,y,w,title,sub,kind='box')=>box(x,y,w,60)+icon(kind,x+w-28,y+19,C.secondary,.78)+rtl(x+w-50,y+25,title,12,C.text,700)+(sub?rtl(x+w-50,y+43,sub,9,C.secondary,400):'')+tx(x+18,y+35,'‹',18,C.tertiary,400,'middle','ltr');
 const indexX=548,indexW=200,mainX=18,mainW=512;
 let z=rect(0,0,IW,IH,C.bg,22)+tx(24,30,'2:04',15,C.text,700,'start','ltr')+rtl(744,84,titles[key],27,C.text,700)+tx(744,108,'PURE PETS  •  OPERATIONS',9,C.primary,700,'end','ltr');
 z+=box(18,126,732,54)+icon('branch',716,143,C.primary,.8)+rtl(688,160,'أم العمد',14,C.text,700)+tx(614,160,'#AMD',10,C.secondary,500,'end','ltr')+rtl(44,160,'تبديل الفرع',11,C.primary,700);
 z+=box(indexX,198,indexW,748)+rtl(indexX+indexW-14,224,'فهرس المساحة',14,C.text,700);
 let iy=240;groups[key].forEach((g,i)=>{z+=box(indexX+8,iy,indexW-16,50,i===0?C.wash:C.surface)+rtl(indexX+indexW-22,iy+31,g,12,i===0?C.primary:C.text,i===0?700:500)+tx(indexX+20,iy+31,'›',18,C.tertiary,500,'middle','ltr');iy+=58;});
 z+=box(mainX,198,mainW,748);
 if(key==='people'){z+=box(mainX+12,218,mainW-24,96)+rtl(mainX+mainW-28,246,'عدد الحسابات',12,C.secondary,500)+rtl(mainX+mainW-28,289,'—',30,C.text,700)+action(mainX+12,330,mainW-24,'استعراض الدليل','search')+rtl(mainX+mainW-22,414,'إدارة الأشخاص',14,C.text,700)+row(mainX+12,430,mainW-24,'إدارة العملاء','اختيار أو إنشاء عميل','person')+row(mainX+12,496,mainW-24,'وصول الفريق','الرتب والصلاحيات','shield')+row(mainX+12,562,mainW-24,'المحادثات','خدمة العملاء','chat');}
 if(key==='work'){z+=box(mainX+12,218,mainW-24,136)+icon('pos',mainX+mainW-50,235,C.primary,.9)+rtl(mainX+mainW-74,256,'نقطة البيع السريعة',17,C.text,700)+rtl(mainX+mainW-74,276,'فاتورة جديدة ومسح الباركود',10,C.secondary,400)+action(mainX+12,292,mainW-24,'بدء البيع','barcode')+rtl(mainX+mainW-22,386,'التنفيذ والمبيعات',14,C.text,700)+row(mainX+12,402,mainW-24,'طلبات التنفيذ','التجهيز والتسليم','box')+row(mainX+12,468,mainW-24,'سجل المبيعات','الإيصالات والاسترجاع','history')+rtl(mainX+mainW-22,554,'المدفوعات والمخزون',14,C.text,700)+row(mainX+12,570,mainW-24,'إدارة المدفوعات','التحصيل والتسويات','wallet');}
 if(key==='ops'){z+=box(mainX+12,218,mainW-24,136)+icon('truck',mainX+mainW-50,235,C.primary,.9)+rtl(mainX+mainW-74,256,'إدارة التوصيل',17,C.text,700)+rtl(mainX+mainW-74,276,'الأسطول والطلبات الميدانية',10,C.secondary,400)+action(mainX+12,292,mainW-24,'دخول مركز التوصيل','arrow')+rtl(mainX+mainW-22,386,'الشركاء والرعاية',14,C.text,700)+row(mainX+12,402,mainW-24,'المزودون','طلبات الانضمام والباقات','users')+row(mainX+12,468,mainW-24,'الرعاية والخدمات','العيادات والفندقة','care')+rtl(mainX+mainW-22,554,'الفروع والمنصة',14,C.text,700)+row(mainX+12,570,mainW-24,'الفروع والوكلاء','الشبكة الميدانية','branch');}
 if(key==='more'){z+=box(mainX+12,218,mainW-24,92)+rect(mainX+mainW-94,232,60,60,C.primary,15)+tx(mainX+mainW-64,270,'PP',20,'#FFFFFF',700,'middle','ltr')+tx(mainX+mainW-112,254,'Pure Pets',18,C.text,700,'end','ltr')+tx(mainX+mainW-112,278,'System Owner',11,C.secondary,400,'end','ltr')+action(mainX+12,326,mainW-24,'إعدادات النظام','gear')+rtl(mainX+mainW-22,408,'التواصل والحوكمة',14,C.text,700)+row(mainX+12,424,mainW-24,'الإشعارات والبث','الإرسال والصندوق','bell')+row(mainX+12,490,mainW-24,'المحاسبة والتدقيق','المالية وسجل الأمان','audit')+rtl(mainX+mainW-22,576,'الكتالوج',14,C.text,700)+row(mainX+12,592,mainW-24,'التصنيفات والإعلانات','البانرات والقوائم','catalog');}
 z+=rect(0,964,IW,60,C.surface,0)+line(0,964,IW,964,C.border,.8)+rtl(IW-24,1000,'نظرة عامة     العمل     العمليات     الأشخاص     المزيد',12,C.secondary,500);
 return `<svg xmlns="http://www.w3.org/2000/svg" width="${IW}" height="${IH}" viewBox="0 0 ${IW} ${IH}">${z}</svg>`;
}
const ipadPieces=keys.map(k=>ipadScreen(k));
const ipadBoard=`<svg xmlns="http://www.w3.org/2000/svg" width="${IW*2+G}" height="${IH*2+G+64}" viewBox="0 0 ${IW*2+G} ${IH*2+G+64}">${rect(0,0,IW*2+G,IH*2+G+64,'#EEE9EC',0)}${tx(IW*2+G-20,29,'C6  •  Adaptive Split Workbench',20,C.text,700,'end','ltr')}${ipadPieces.map((p,i)=>`<g transform="translate(${(i%2)*(IW+G)} ${64+Math.floor(i/2)*(IH+G)})">${p.replace(/^<svg[^>]*>/,'').replace(/<\/svg>$/,'')}</g>`).join('')}</svg>`;
const ipadOut=path.join(ROOT,'prototype-c6-ipad-landscape.png');await sharp(Buffer.from(ipadBoard)).png().toFile(ipadOut);console.log('C6-IPAD-LANDSCAPE',ipadOut);
const PW=768,PH=1024;const portraitPieces=keys.map(k=>ipadPortraitScreen(k));const portraitBoard=`<svg xmlns="http://www.w3.org/2000/svg" width="${PW*2+G}" height="${PH*2+G+64}" viewBox="0 0 ${PW*2+G} ${PH*2+G+64}">${rect(0,0,PW*2+G,PH*2+G+64,'#EEE9EC',0)}${tx(PW*2+G-20,29,'C6  •  iPad Portrait 768 × 1024',20,C.text,700,'end','ltr')}${portraitPieces.map((p,i)=>`<g transform="translate(${(i%2)*(PW+G)} ${64+Math.floor(i/2)*(PH+G)})">${p.replace(/^<svg[^>]*>/,'').replace(/<\/svg>$/,'')}</g>`).join('')}</svg>`;const portraitOut=path.join(ROOT,'prototype-c6-ipad-portrait.png');await sharp(Buffer.from(portraitBoard)).png().toFile(portraitOut);console.log('C6-IPAD-PORTRAIT',portraitOut);
