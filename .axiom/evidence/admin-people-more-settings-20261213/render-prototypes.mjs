import fs from "node:fs";
import path from "node:path";
import sharp from "/Users/mohammedahmed/node_modules/sharp/lib/index.js";

const W = 393, H = 852, GAP = 18, TOTAL_W = W * 3 + GAP * 2;
const C = {
  bg:"#F8F8F9", surface:"#FFFFFF", elevated:"#FFFDFC", control:"#F7F1ED",
  primary:"#CB2654", primaryPressed:"#A91E46", primaryWash:"#F6E2E8",
  text:"#2A1D21", secondary:"#75666B", tertiary:"#9B8F94",
  border:"#EEDDE3", divider:"#E6DADD", success:"#249A50",
  blue:"#4C789E", orange:"#B57B38", dark:"#141416", darkText:"#F4F4F6"
};
const escapeXML = v => String(v).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;");
const rect = (x,y,w,h,fill,r=0,stroke="none",sw=0) => '<rect x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" rx="'+r+'" fill="'+fill+'" stroke="'+stroke+'" stroke-width="'+sw+'"/>';
const line = (x1,y1,x2,y2,color=C.divider,sw=1) => '<path d="M'+x1+' '+y1+' L'+x2+' '+y2+'" fill="none" stroke="'+color+'" stroke-width="'+sw+'" stroke-linecap="round"/>';
const circle = (cx,cy,r,fill,stroke="none",sw=0) => '<circle cx="'+cx+'" cy="'+cy+'" r="'+r+'" fill="'+fill+'" stroke="'+stroke+'" stroke-width="'+sw+'"/>';
function tx(x,y,value,size=16,color=C.text,weight=500,anchor="end",family="Beiruti") {
  return '<text x="'+x+'" y="'+y+'" text-anchor="'+anchor+'" font-family="'+family+'" font-size="'+size+'" font-weight="'+weight+'" fill="'+color+'">'+escapeXML(value)+'</text>';
}
function icon(kind,x,y,color=C.secondary,s=1) {
  const p = (d,sw=1.8) => '<path d="'+d+'" fill="none" stroke="'+color+'" stroke-width="'+sw+'" stroke-linecap="round" stroke-linejoin="round"/>';
  const c = (cx,cy,r) => '<circle cx="'+cx+'" cy="'+cy+'" r="'+r+'" fill="none" stroke="'+color+'" stroke-width="1.8"/>';
  let body = "";
  if (kind==="search") body = c(9,9,6)+p("M13.5 13.5 L19 19");
  else if (kind==="users") body = c(7,7,3)+c(16,8,3)+p("M1.5 19 C2 14 12 14 12.5 19")+p("M12 19 C12.5 15 20 14.5 21 19");
  else if (kind==="chat") body = p("M3 4.5 H19 A2 2 0 0 1 21 6.5 V15 A2 2 0 0 1 19 17 H9 L4 21 V17 H3 A2 2 0 0 1 1 15 V6.5 A2 2 0 0 1 3 4.5 Z");
  else if (kind==="shield") body = p("M11 1.5 L20 5 V11 C20 16 16 19.5 11 22 C6 19.5 2 16 2 11 V5 Z")+p("M7.5 11.5 L10 14 L15.5 8.5");
  else if (kind==="branch") body = p("M3 20 V5 H19 V20")+p("M1 20 H21")+p("M7 8 H9 M13 8 H15 M7 12 H9 M13 12 H15 M10 20 V16 H13 V20");
  else if (kind==="gear") body = c(11,11,4)+p("M11 1 V4 M11 18 V21 M1 11 H4 M18 11 H21 M4 4 L6 6 M16 16 L18 18 M18 4 L16 6 M6 16 L4 18",1.6);
  else if (kind==="bell") body = p("M4 16 H18 L16.5 13 V9 A5.5 5.5 0 0 0 5.5 9 V13 Z")+p("M9 19 C9.5 21 12.5 21 13 19");
  else if (kind==="wallet") body = p("M3 5 H18 A2 2 0 0 1 20 7 V18 A2 2 0 0 1 18 20 H3 A2 2 0 0 1 1 18 V7 A2 2 0 0 1 3 5 Z")+p("M1.5 9 H20")+circle(15.5,14,1.1,color);
  else if (kind==="person") body = c(11,7,4)+p("M3 21 C3 15 19 15 19 21");
  else if (kind==="list") body = p("M5 5 H20 M5 11 H20 M5 17 H20 M1.5 5 H2 M1.5 11 H2 M1.5 17 H2");
  else if (kind==="lock") body = p("M5 10 V7 A6 6 0 0 1 17 7 V10")+p("M3 10 H19 V21 H3 Z")+c(11,15,1);
  else if (kind==="database") body = p("M2 5 C2 1 20 1 20 5 C20 9 2 9 2 5 Z")+p("M2 5 V17 C2 21 20 21 20 17 V5")+p("M2 11 C2 15 20 15 20 11");
  else body = c(11,11,7);
  return '<g transform="translate('+x+' '+y+') scale('+s+')">'+body+'</g>';
}
function statusBar() {
  return tx(24,31,"10:09",16,"#171317",700,"start","Arial")+
    '<g transform="translate(306 15)" fill="#171317"><rect x="0" y="5" width="3" height="11" rx="1"/><rect x="5" y="3" width="3" height="13" rx="1"/><rect x="10" y="1" width="3" height="15" rx="1"/><rect x="15" y="0" width="3" height="16" rx="1"/></g>'+
    '<path d="M334 24 Q345 13 356 24 M338 27 Q345 20 352 27 M343 30 Q345 28 347 30" fill="none" stroke="#171317" stroke-width="2" stroke-linecap="round"/>'+
    rect(362,16,25,13,"none",4,"#35B96C",1.4)+rect(364,18,19,9,"#35B96C",2)+rect(388,20,2,5,"#35B96C",1);
}
function shell(title,subtitle,selectedTab="people") {
  let s = rect(0,0,W,H,C.bg,28)+statusBar();
  s += tx(369,77,"PURE PETS • OPERATIONS",10,C.primary,700,"end","Arial");
  s += tx(369,119,title,27,C.text,700);
  s += tx(369,145,subtitle,13,C.secondary,400);
  if (selectedTab!=="settings") s += branchBar(163);
  return s;
}
function branchBar(y) {
  return rect(18,y,W-36,56,C.surface,16,C.border,0.8)+
    rect(29,y+8,40,40,C.primaryWash,13)+icon("branch",39,y+17,C.primary,1.0)+
    tx(352,y+24,"أم العمد",16,C.text,700)+
    tx(352,y+43,"#AMD",11,C.secondary,500)+
    tx(91,y+34,"تبديل",12,C.primary,700,"start");
}
function bottomNav(selected) {
  const labels = [{id:"overview",label:"نظرة عامة",x:39},{id:"work",label:"العمل",x:116},{id:"ops",label:"العمليات",x:196},{id:"people",label:"الأشخاص",x:276},{id:"more",label:"المزيد",x:354}];
  let s = rect(0,770,W,82,C.surface,0)+line(0,770,W,770,C.border,1);
  for (const item of labels) {
    const active = item.id===selected;
    if (active) s += rect(item.x-31,778,62,56,C.primaryWash,18);
    const color = active ? C.primary : C.secondary;
    if (item.id==="overview") s += icon("list",item.x-10,786,color,0.9);
    if (item.id==="work") s += icon("wallet",item.x-10,786,color,0.9);
    if (item.id==="ops") s += icon("gear",item.x-10,786,color,0.9);
    if (item.id==="people") s += icon("users",item.x-10,786,color,0.9);
    if (item.id==="more") s += icon("list",item.x-10,786,color,0.9);
    s += tx(item.x,835,item.label,11,active?C.text:C.secondary,active?700:400,"middle");
  }
  return s;
}
function section(title,y,subtitle="") {
  let s = tx(369,y,title,16,C.text,700);
  if (subtitle) s += tx(369,y+18,subtitle,11,C.secondary,400);
  return s;
}
function row(y,title,sub,kind="list",accent=false,withLine=true) {
  let s = rect(18,y,W-36,58,C.surface,14,accent?C.primaryWash:C.border,0.7);
  s += rect(30,y+9,40,40,accent?C.primaryWash:C.control,12);
  s += icon(kind,40,y+18,accent?C.primary:C.secondary,0.9);
  s += tx(352,y+25,title,15,C.text,700);
  if (sub) s += tx(352,y+44,sub,11,C.secondary,400);
  s += tx(54,y+36,"‹",21,C.tertiary,400,"middle","Arial");
  if (withLine) s += "";
  return s;
}
function metricCard(y,mode="hero") {
  if (mode==="inline") {
    return tx(369,y+22,"86",28,C.text,700)+tx(318,y+20,"حساب مسجل",12,C.secondary,400)+tx(369,y+48,"استعراض دليل العملاء",13,C.primary,700);
  }
  return rect(18,y,W-36,174,C.surface,20,C.border,0.8)+
    tx(352,y+30,"منظومة وسجلات العملاء",17,C.text,700)+
    tx(352,y+51,"فحص الحسابات والملفات الشخصية",12,C.secondary,400)+
    tx(352,y+105,"86",42,C.text,700)+
    tx(300,y+103,"حساب مسجل",13,C.secondary,400)+
    rect(30,y+126,W-60,36,C.primaryWash,11)+
    icon("search",44,y+135,C.primary,0.75)+
    tx(342,y+150,"استعراض دليل العملاء",14,C.primary,700);
}
function peopleScreen(v) {
  let s = shell("الأشخاص","سجلات العملاء ووصول الفريق والمحادثات","people");
  if (v==="C1") {
    s += metricCard(238,"hero");
    s += section("إدارة الأشخاص",437,"المسارات المتاحة حسب صلاحياتك");
    s += row(466,"إدارة العملاء","اختيار أو إنشاء عميل في نقطة البيع","users");
    s += row(532,"إدارة وصول الفريق","الرتب والمستويات والصلاحيات","shield");
    s += row(598,"المحادثات","خدمة العملاء والدعم","chat");
    s += rect(18,668,W-36,76,C.elevated,16,C.border,0.7)+icon("lock",31,686,C.secondary,0.9)+tx(352,695,"سياسات الأمان والحوكمة",14,C.text,700)+tx(352,720,"تظهر الصلاحيات من مصدرها الفعلي، دون مؤشر صحة افتراضي.",10,C.secondary,400);
  } else if (v==="C2") {
    s += rect(18,238,W-36,68,C.surface,16,C.border,0.8)+rect(30,250,42,42,C.primary,14)+tx(51,278,"S",20,"#FFFFFF",700,"middle","Arial")+tx(352,263,"سياق الإدارة",15,C.text,700)+tx(352,286,"أم العمد • مشرف عام",12,C.secondary,400);
    s += rect(350,324,3,365,C.primary,1);
    s += section("دليل العملاء",359,"المساحة الأساسية لإدارة ملفات العملاء");
    s += tx(352,420,"86",38,C.text,700)+tx(300,416,"حساب مسجل",12,C.secondary,400);
    s += rect(30,440,W-60,44,C.primary,13)+tx(340,468,"استعراض الدليل",14,"#FFFFFF",700);
    s += section("الفريق",520,"الرتب ومستويات الوصول");
    s += row(536,"إدارة وصول الفريق","إدارة الأدوار والصلاحيات","shield");
    s += section("الدعم",620,"التواصل مع العملاء");
    s += row(636,"المحادثات","خدمة العملاء والدعم","chat");
  } else if (v==="C3") {
    s += tx(369,252,"ابدأ مهمة",17,C.text,700);
    const tiles = [
      [18,274,"86","دليل العملاء","users",true],
      [205,274,"","عملاء نقاط البيع","person",false],
      [18,421,"","وصول الفريق","shield",false],
      [205,421,"","المحادثات","chat",false]
    ];
    for (const [x,y,count,label,kind,active] of tiles) {
      s += rect(x,y,170,132,active?C.primaryWash:C.surface,18,active?C.primary:C.border,active?1.4:0.8);
      s += icon(kind,x+18,y+18,active?C.primary:C.secondary,1.0);
      if (count) s += tx(x+152,y+52,count,30,C.text,700);
      s += tx(x+152,y+86,label,15,C.text,700);
      s += tx(x+152,y+111,"فتح",11,active?C.primary:C.secondary,600);
    }
    s += rect(18,575,W-36,110,C.elevated,16,C.border,0.8)+icon("lock",31,594,C.secondary,0.9)+tx(352,603,"الوصول والحوكمة",14,C.text,700)+tx(352,628,"المسارات تظهر وفق الصلاحيات الحالية.",11,C.secondary,400)+tx(352,651,"لا توجد إشارة حالة غير موثقة.",11,C.secondary,400);
  } else if (v==="C4") {
    s += tx(369,252,"مساحات الأشخاص",17,C.text,700);
    const tiles = [
      [18,275,"العملاء","86 حساباً","users",C.primaryWash],
      [205,275,"نقاط البيع","اختيار أو إضافة","person",C.control],
      [18,438,"الفريق","الأدوار والصلاحيات","shield",C.control],
      [205,438,"الدعم","المحادثات","chat",C.control]
    ];
    for (const [x,y,title,sub,kind,fill] of tiles) {
      s += rect(x,y,170,146,C.surface,18,C.border,0.8)+rect(x+118,y+14,38,38,fill,12)+icon(kind,x+127,y+22,C.primary,0.8)+tx(x+152,y+79,title,16,C.text,700)+tx(x+152,y+104,sub,11,C.secondary,400)+tx(x+152,y+129,"فتح المساحة",10,C.primary,600);
    }
    s += tx(369,625,"حوكمة الوصول",15,C.text,700)+tx(369,647,"الأدوار والامتيازات وسجلات التدقيق",11,C.secondary,400);
  } else if (v==="C5") {
    s += rect(18,238,W-36,76,C.surface,16,C.border,0.8)+tx(352,268,"86",34,C.text,700)+tx(292,266,"حساب مسجل",12,C.secondary,400)+tx(352,294,"دليل العملاء",13,C.primary,700);
    s += section("العملاء",348);
    s += row(366,"استعراض دليل العملاء","الحسابات والملفات الشخصية","users",true,false);
    s += row(432,"إدارة العملاء","اختيار أو إنشاء عميل في نقطة البيع","person",false,false);
    s += line(30,500,363,500);
    s += section("الفريق والدعم",532);
    s += row(550,"إدارة وصول الفريق","الرتب والمستويات والصلاحيات","shield",false,false);
    s += row(616,"المحادثات","خدمة العملاء والدعم","chat",false,false);
    s += tx(352,714,"سياسات الأمان والحوكمة",12,C.secondary,500);
  } else {
    s += rect(18,238,W-36,112,C.surface,18,C.border,0.8)+tx(352,270,"عدد الحسابات المسجلة",13,C.secondary,500)+tx(352,318,"86",40,C.text,700)+tx(285,314,"آخر قيمة متاحة",11,C.secondary,400)+line(30,333,363,333,C.border,0.8);
    s += section("المهام المتاحة",381,"تُعرض وفق الصلاحيات الفعلية");
    s += row(409,"دليل العملاء","الحسابات والملفات الشخصية","users",true);
    s += row(475,"إدارة وصول الفريق","الرتب والمستويات والصلاحيات","shield");
    s += row(541,"المحادثات","خدمة العملاء والدعم","chat");
    s += rect(18,617,W-36,92,C.elevated,16,C.border,0.8)+tx(352,646,"حالة البيانات",14,C.text,700)+tx(352,671,"لا يُعرض وقت تحديث ما لم يقدمه المصدر.",11,C.secondary,400);
  }
  return s+bottomNav("people");
}
function moreScreen(v) {
  let s = shell("المزيد","لوحة التحكم والاتصالات والحوكمة المركزية","more");
  if (v==="C1") {
    s += rect(18,238,W-36,90,C.surface,18,C.border,0.8)+rect(30,254,54,54,C.primary,16)+tx(57,290,"S",24,"#FFFFFF",700,"middle","Arial")+tx(352,270,"sam",20,C.text,700)+tx(352,297,"Super Admin",12,C.secondary,400);
    s += row(341,"الملف الشخصي","بيانات الحساب الإداري","person");
    s += row(407,"مركز العمليات","الحالة التشغيلية من مصدرها","database");
    s += rect(18,477,W-36,58,C.primary,16)+icon("gear",34,494,"#FFFFFF",1)+tx(352,512,"إعدادات النظام والتطبيق",16,"#FFFFFF",700);
    s += section("الاتصالات",559);
    s += row(582,"إرسال إشعار","صياغة وبث إشعار Push","bell");
    s += row(648,"صندوق الإشعارات","سجل التنبيهات","list");
  } else if (v==="C2") {
    s += rect(18,238,W-36,136,C.surface,18,C.border,0.8)+rect(30,254,54,54,C.primary,16)+tx(57,290,"S",24,"#FFFFFF",700,"middle","Arial")+tx(352,269,"sam",20,C.text,700)+tx(352,294,"Super Admin",12,C.secondary,400)+tx(352,339,"#AMD  •  أم العمد",12,C.primary,600);
    s += rect(350,394,3,290,C.primary,1);
    s += section("الحساب",414);
    s += row(430,"الملف الشخصي","إدارة الهوية الإدارية","person");
    s += row(496,"إعدادات النظام والتطبيق","التفضيلات والذاكرة والتراخيص","gear",true);
    s += section("العمليات",578);
    s += row(596,"مركز العمليات","مراجعة العناصر التشغيلية","database");
    s += row(662,"الاتصالات والحوكمة","الإشعارات والمحاسبة والتدقيق","bell");
  } else if (v==="C3") {
    s += rect(18,238,W-36,72,C.surface,16,C.border,0.8)+rect(30,252,44,44,C.primary,13)+tx(52,281,"S",20,"#FFFFFF",700,"middle","Arial")+tx(352,267,"sam",17,C.text,700)+tx(352,290,"Super Admin",11,C.secondary,400);
    s += tx(369,340,"اختصارات الإدارة",16,C.text,700);
    const tiles = [
      [18,356,"الإعدادات","gear",true],[205,356,"مركز العمليات","database",false],
      [18,470,"إرسال إشعار","bell",false],[205,470,"الإشعارات","list",false],
      [18,584,"المحاسبة","wallet",false],[205,584,"سجل التدقيق","shield",false]
    ];
    for (const [x,y,label,kind,active] of tiles) {
      s += rect(x,y,170,98,active?C.primaryWash:C.surface,16,active?C.primary:C.border,active?1.3:0.8)+icon(kind,x+18,y+17,active?C.primary:C.secondary,0.95)+tx(x+150,y+58,label,14,C.text,700);
    }
  } else if (v==="C4") {
    s += rect(18,238,W-36,76,C.surface,16,C.border,0.8)+rect(30,252,44,44,C.primary,13)+tx(52,281,"S",20,"#FFFFFF",700,"middle","Arial")+tx(352,268,"sam",18,C.text,700)+tx(352,291,"Super Admin",11,C.secondary,400);
    const cards = [
      [18,330,"الاتصالات","إرسال الإشعارات","bell"],
      [205,330,"الحوكمة","المحاسبة والتدقيق","shield"],
      [18,486,"التجارة","الفئات والإعلانات","wallet"],
      [205,486,"المنصة","إعدادات النظام","gear"]
    ];
    for (const [x,y,title,sub,kind] of cards) {
      s += rect(x,y,170,140,C.surface,18,C.border,0.8)+rect(x+116,y+14,40,40,C.primaryWash,12)+icon(kind,x+125,y+23,C.primary,0.85)+tx(x+150,y+80,title,16,C.text,700)+tx(x+150,y+106,sub,11,C.secondary,400)+tx(x+150,y+127,"فتح",10,C.primary,600);
    }
    s += tx(369,665,"الحساب والجلسة",13,C.secondary,500);
  } else if (v==="C5") {
    s += rect(18,238,W-36,82,C.surface,16,C.border,0.8)+rect(30,254,44,44,C.primary,13)+tx(52,282,"S",20,"#FFFFFF",700,"middle","Arial")+tx(352,269,"sam",18,C.text,700)+tx(352,294,"Super Admin",11,C.secondary,400);
    s += section("الحساب",352);
    s += row(372,"الملف الشخصي","بيانات المسؤول","person",false,false);
    s += row(438,"إعدادات النظام والتطبيق","التفضيلات والذاكرة","gear",true,false);
    s += section("الاتصالات",518);
    s += row(536,"إرسال إشعار","صياغة وبث إشعار Push","bell",false,false);
    s += row(602,"صندوق الإشعارات","سجل التنبيهات","list",false,false);
    s += section("الحوكمة",682);
  } else {
    s += rect(18,238,W-36,106,C.surface,18,C.border,0.8)+rect(30,256,52,52,C.primary,15)+tx(56,291,"S",23,"#FFFFFF",700,"middle","Arial")+tx(352,268,"sam",20,C.text,700)+tx(352,294,"Super Admin",12,C.secondary,400)+tx(352,324,"سياق الفرع: أم العمد",11,C.secondary,400);
    s += row(357,"مركز العمليات","عناصر التشغيل من المصدر الحالي","database");
    s += rect(18,423,W-36,58,C.primary,16)+icon("gear",34,440,"#FFFFFF",1)+tx(352,458,"إعدادات النظام والتطبيق",16,"#FFFFFF",700);
    s += section("المسارات الإدارية",501);
    s += row(524,"إرسال إشعار","إجراء إرسال يدوي","bell");
    s += row(590,"المحاسبة","الدفتر المالي","wallet");
    s += row(656,"سجل التدقيق","العمليات والرقابة","shield");
  }
  return s+bottomNav("more");
}
function settingsHeader() {
  let s = rect(0,0,W,H,C.bg,28)+statusBar();
  s += rect(18,54,44,44,C.surface,14,C.border,0.8)+tx(40,83,"‹",29,C.text,500,"middle","Arial");
  s += tx(369,76,"إعدادات النظام والتطبيق",19,C.text,700);
  s += tx(369,97,"المزيد",10,C.success,500);
  return s;
}
function settingsProfile(y=118,variant="C1") {
  return rect(18,y,W-36,116,C.surface,18,C.border,0.8)+
    rect(30,y+18,54,54,C.primary,16)+tx(57,y+53,"S",23,"#FFFFFF",700,"middle","Arial")+
    tx(352,y+34,"sam",18,C.text,700)+tx(352,y+58,"مشرف عام للنظام",12,C.primary,600)+
    tx(352,y+87,"الحساب الحالي • مساحة العمل",11,C.secondary,400)+
    rect(30,y+92,82,18,C.primaryWash,7)+tx(71,y+105,"الصلاحيات",9,C.primary,600,"middle");
}
function telemetry(y=250,compact=false) {
  let h = compact?178:220;
  let s = rect(18,y,W-36,h,C.surface,18,C.border,0.8)+tx(352,y+28,"حالة البيئة والمنصة السحابية",15,C.text,700);
  const rows = [
    ["قاعدة بيانات Firestore","لم يُفحص بعد","database"],
    ["وظائف Cloud Functions","لم يُفحص","gear"],
    ["حماية App Check","غير متحقق هنا","shield"],
    ["إصدار التطبيق السيادي","1.0 (1)","list"]
  ];
  let yy=y+46;
  for (const [title,value,kind] of rows) {
    s += icon(kind,34,yy+2,C.secondary,0.78)+tx(352,yy+16,title,12,C.text,500)+tx(160,yy+16,value,10,C.secondary,500,"start");
    if (!compact) s += line(30,yy+26,363,yy+26,C.divider,0.7);
    yy += compact?27:34;
  }
  s += rect(30,y+h-43,W-60,32,C.primaryWash,10,C.primary,0.5)+tx(342,y+h-22,"فحص اتصال Firestore",12,C.primary,700);
  return s;
}
function appearance(y=500,compact=false) {
  const h=compact?118:137;
  let s = rect(18,y,W-36,h,C.surface,18,C.border,0.8)+tx(352,y+26,"المظهر",14,C.text,700);
  const options = [["فاتح",30],["داكن",143],["النظام",256]];
  for (const [label,x] of options) {
    const active = label==="النظام";
    s += rect(x,y+38,102,38,active?C.primaryWash:C.bg,11,active?C.primary:C.border,active?1.4:0.8)+tx(x+51,y+62,label,12,active?C.primary:C.secondary,700,"middle");
  }
  s += line(30,y+88,363,y+88,C.divider,0.7)+tx(352,y+109,"اللغة والاهتزازات",12,C.text,600)+tx(48,y+109,"العربية • مفعّلة",10,C.secondary,400,"start");
  return s;
}
function settingsScreen(v) {
  let s = settingsHeader();
  if (v==="C1") {
    s += settingsProfile(118);
    s += telemetry(250,false);
    s += appearance(487,false);
    s += rect(18,636,W-36,88,C.surface,16,C.border,0.8)+tx(352,661,"الوحدات الإدارية",14,C.text,700)+tx(352,687,"الإشعارات • المحاسبة • سجل التدقيق",11,C.secondary,400)+tx(352,711,"الذاكرة والجلسة",11,C.primary,600);
  } else if (v==="C2") {
    s += settingsProfile(118);
    s += rect(350,252,3,430,C.primary,1);
    s += section("المنصة",270,"معلومات التحقق من الخدمات");
    s += telemetry(292,true);
    s += section("التفضيلات",492);
    s += appearance(510,true);
    s += section("الحماية",650);
    s += row(668,"خزنة الأمان","حماية الجلسة","lock");
  } else if (v==="C3") {
    s += settingsProfile(118);
    s += tx(369,263,"التحكم السريع",16,C.text,700);
    const tiles = [
      [18,282,"فاتح","appearance",false],[205,282,"داكن","appearance",false],
      [18,382,"النظام","appearance",true],[205,382,"اللغة","list",false],
      [18,482,"الاهتزازات","gear",false],[205,482,"خزنة الأمان","lock",false]
    ];
    for (const [x,y,label,kind,active] of tiles) {
      s += rect(x,y,170,84,active?C.primaryWash:C.surface,15,active?C.primary:C.border,active?1.2:0.8)+icon(kind,x+17,y+17,active?C.primary:C.secondary,0.85)+tx(x+150,y+55,label,13,C.text,700);
    }
    s += telemetry(590,true);
  } else if (v==="C4") {
    s += settingsProfile(118);
    s += section("مساحات الإعدادات",260);
    const cards = [
      [18,280,"المنصة","Firestore • App Check","database"],
      [205,280,"المظهر","فاتح • داكن • النظام","gear"],
      [18,424,"اللغة","العربية • English","list"],
      [205,424,"الحماية","الصلاحيات • الخزنة","lock"],
      [18,568,"التخزين","الذاكرة المؤقتة","wallet"],
      [205,568,"الجلسة","المساعدة • تسجيل الخروج","person"]
    ];
    for (const [x,y,title,sub,kind] of cards) {
      s += rect(x,y,170,126,C.surface,16,C.border,0.8)+icon(kind,x+18,y+18,C.primary,0.85)+tx(x+150,y+66,title,14,C.text,700)+tx(x+150,y+91,sub,10,C.secondary,400);
    }
  } else if (v==="C5") {
    s += settingsProfile(118);
    s += section("حالة المنصة",252);
    const rows = [
      ["Firestore","لم يُفحص بعد","database"],
      ["Cloud Functions","لم يُفحص","gear"],
      ["App Check","غير متحقق هنا","shield"],
      ["إصدار التطبيق","1.0 (1)","list"]
    ];
    let y=274;
    for (const [a,b,k] of rows) {
      s += icon(k,32,y+10,C.secondary,0.75)+tx(352,y+24,a,12,C.text,500)+tx(44,y+24,b,10,C.secondary,400,"start")+line(30,y+38,363,y+38);
      y+=43;
    }
    s += rect(18,457,W-36,42,C.primary,12)+tx(342,484,"فحص اتصال Firestore",12,"#FFFFFF",700);
    s += section("التفضيلات",526);
    s += row(544,"المظهر","فاتح • داكن • حسب النظام","gear",false,false);
    s += row(610,"اللغة","العربية (RTL)","list",false,false);
    s += row(676,"الاهتزازات","تغذية راجعة لمسية","gear",false,false);
  } else {
    s += settingsProfile(118);
    s += rect(18,250,W-36,218,C.surface,18,C.border,0.8)+tx(352,280,"حالة المنصة",15,C.text,700)+tx(352,302,"حالات التحقق كما وردت من المصدر",10,C.secondary,400);
    const rows=[["Firestore","لم يُفحص بعد"],["Cloud Functions","لم يُفحص"],["App Check","غير متحقق هنا"]];
    let y=330;
    for (const [a,b] of rows) {
      s += tx(352,y,a,12,C.text,500)+tx(42,y,b,11,C.secondary,400,"start")+line(30,y+13,363,y+13,C.divider,0.7);
      y+=40;
    }
    s += rect(30,425,W-60,30,C.primaryWash,10,C.primary,0.5)+tx(342,445,"فحص اتصال Firestore",11,C.primary,700);
    s += appearance(484,false);
    s += rect(18,637,W-36,86,C.surface,16,C.border,0.8)+tx(352,662,"التخزين والجلسة",14,C.text,700)+tx(352,688,"الذاكرة المؤقتة • خزنة الأمان • تسجيل الخروج",11,C.secondary,400);
  }
  return s;
}
const variants = ["C1","C2","C3","C4","C5","C6"];
for (const v of variants) {
  const pieces = [peopleScreen(v),moreScreen(v),settingsScreen(v)];
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="'+TOTAL_W+'" height="'+H+'" viewBox="0 0 '+TOTAL_W+' '+H+'">'+
    rect(0,0,TOTAL_W,H,"#F0ECEF",0)+
    pieces.map((p,i)=>'<g transform="translate('+(i*(W+GAP))+' 0)">'+p+'</g>').join("")+
    '</svg>';
  const output = path.join(process.cwd(),"prototype-"+v.toLowerCase()+".png");
  await sharp(Buffer.from(svg)).png().toFile(output);
  console.log(v,output);
}