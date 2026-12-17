#!/usr/bin/env python3
"""Render AXIOM OMEGA 1.3.0 prototypes (S1-S6 + multi-state S6) for CommandPOSDeck."""
import base64
import os
import subprocess
from pathlib import Path
from PIL import Image

ROOT = Path("/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects")
OUT = ROOT / "Pure Pets Admin/DesignArtifacts/POSRegisterSlipAXO-2026-12-17/prototypes"
OUT.mkdir(parents=True, exist_ok=True)

FONT_DIR = ROOT / "Pure Pets Admin/PurePetsAdmin/Resourses"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"


def font_face_css():
    faces = []
    for fname, weight in [("Beiruti-Regular.ttf", 400), ("Beiruti-Medium.ttf", 500), ("Beiruti-SemiBold.ttf", 600), ("Beiruti-Bold.ttf", 700)]:
        p = FONT_DIR / fname
        if p.exists():
            b64 = base64.b64encode(p.read_bytes()).decode("ascii")
            faces.append(f"@font-face {{ font-family: 'Beiruti'; src: url(data:font/ttf;base64,{b64}) format('truetype'); font-weight: {weight}; font-style: normal; }}")
    return "\n".join(faces)


FONTS_CSS = font_face_css()


def render_html(html: str, png_path: Path, width: int, height: int):
    tmp_html = Path("/tmp/pos_slip_proto.html")
    raw_png = Path("/tmp/pos_slip_proto_raw.png")
    tmp_html.write_text(html, encoding="utf-8")
    win_w = max(width + 40, 520)
    win_h = max(height + 40, 520)
    cmd = [
        CHROME,
        "--headless=new",
        "--no-sandbox",
        "--disable-gpu",
        "--disable-dev-shm-usage",
        "--user-data-dir=/tmp/chrome_pos_slip_axo",
        f"--window-size={win_w},{win_h}",
        "--force-device-scale-factor=2",
        f"--screenshot={raw_png}",
        f"file://{tmp_html}",
    ]
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    im = Image.open(raw_png)
    crop = im.crop((0, 0, width * 2, height * 2))
    crop.save(png_path)


def svg_icon(name: str, color: str = "currentColor", size: int = 18) -> str:
    icons = {
        "building": f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="{color}" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="4" y="2" width="16" height="20" rx="2"/><path d="M9 22v-4h6v4"/><path d="M8 6h.01M16 6h.01M12 6h.01M8 10h.01M16 10h.01M12 10h.01M8 14h.01M16 14h.01M12 14h.01"/></svg>',
        "refresh": f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="{color}" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a9 9 0 1 1-3-6.7L21 8"/><path d="M21 3v5h-5"/></svg>',
        "chev_down": f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="{color}" stroke-width="2.3" stroke-linecap="round" stroke-linejoin="round"><path d="m6 9 6 6 6-6"/></svg>',
        "chev_up": f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="{color}" stroke-width="2.3" stroke-linecap="round" stroke-linejoin="round"><path d="m18 15-6-6-6 6"/></svg>',
        "barcode": f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="{color}" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M3 7V5a2 2 0 0 1 2-2h2"/><path d="M17 3h2a2 2 0 0 1 2 2v2"/><path d="M21 17v2a2 2 0 0 1-2 2h-2"/><path d="M7 21H5a2 2 0 0 1-2-2v-2"/><path d="M8 8v8M11 8v8M14 8v8M16 8v8"/></svg>',
        "arrow_left": f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="{color}" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M19 12H5"/><path d="m12 19-7-7 7-7"/></svg>',
        "arrow_right": f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="{color}" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14"/><path d="m12 5 7 7-7 7"/></svg>',
        "check": f'<svg width="{size}" height="{size}" viewBox="0 0 24 24" fill="none" stroke="{color}" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="m9 12 2 2 4-4"/></svg>',
    }
    return icons[name]


def build_card_html(
    variant: str,
    label: str,
    locale: str = "ar",
    dark: bool = False,
    expanded: bool = False,
    ipad: bool = False,
    width: int = 393,
    height: int = 445,
):
    is_rtl = locale == "ar"
    dir_str = "rtl" if is_rtl else "ltr"

    bg = "#141013" if dark else "#F5F3F5"
    surface = "#20191D" if dark else "#FFFFFF"
    control = "#2A2126" if dark else "#FBF8F9"
    text_primary = "#F7F2F4" if dark else "#231B1F"
    text_secondary = "#B8A8B0" if dark else "#75686F"
    hairline = "rgba(255,255,255,0.11)" if dark else "rgba(182,158,168,0.34)"
    accent = "#D64E75" if dark else "#B53158"
    cta_grad = (
        "linear-gradient(135deg, #B83359 0%, #9E274A 100%)"
        if dark
        else "linear-gradient(135deg, #B53158 0%, #BC3E63 100%)"
    )

    t = (
        {
            "title": "نقطة البيع",
            "branch": "um amad",
            "updated": "آخر تحديث 9:45 م",
            "gross": "إجمالي مبيعات اليوم",
            "receipts": "1 الفواتير",
            "amount": "2380.00 ر.ق",
            "cta": "ابدأ عملية بيع",
            "cue": "امسح منتجًا أو أضفه للسلة.",
            "ready": "جاهز للبيع",
            "more": "المزيد من إجراءات نقطة البيع",
            "avail": "4 إجراءات متاحة",
            "cash": "نقدي",
            "card": "بطاقة",
            "credit": "آجل",
            "net": "صافي المبيعات",
            "quick": "مسح سريع",
        }
        if is_rtl
        else {
            "title": "Point of sale",
            "branch": "um amad",
            "updated": "Last updated 9:45 PM",
            "gross": "Today's Gross Sales",
            "receipts": "1 Receipts",
            "amount": "2380.00 QAR",
            "cta": "Start a sale",
            "cue": "Scan or add an item.",
            "ready": "Ready to sell",
            "more": "More POS actions",
            "avail": "4 available",
            "cash": "Cash",
            "card": "Card",
            "credit": "Credit",
            "net": "Net sales",
            "quick": "Quick scan",
        }
    )

    # Variant-specific styling parameters
    inset = 14
    top_radius = 16
    cta_radius = 18
    slip_border = ""
    slip_bottom_shadow = ""
    slot_lip_html = ""
    perforation_html = ""
    cta_top_rim = ""
    cta_extra_shadow = "0 6px 16px rgba(181,49,88,0.16)" if not dark else "0 8px 18px rgba(0,0,0,0.34)"
    slip_fill = (
        f"linear-gradient(180deg, rgba(181,49,88,{'0.15' if dark else '0.095'}) 0%, rgba(181,49,88,{'0.06' if dark else '0.03'}) 70%, {control} 100%)"
    )

    if variant == "S1":
        inset = 14
        top_radius = 16
        slip_border = f"border: 0.8px solid {hairline}; border-bottom: none;"
        slip_bottom_shadow = f"""
        <div style="position:absolute;left:0;right:0;bottom:0;height:12px;pointer-events:none;
          background:linear-gradient(to top, rgba(130,24,56,{'0.28' if dark else '0.11'}), transparent);"></div>
        """
    elif variant == "S2":
        inset = 14
        top_radius = 16
        slip_border = f"border: 0.8px solid {hairline}; border-bottom: none;"
        slip_bottom_shadow = f"""
        <div style="position:absolute;left:0;right:0;bottom:0;height:14px;pointer-events:none;
          background:linear-gradient(to top, rgba(60,12,28,{'0.40' if dark else '0.18'}), transparent);"></div>
        """
        slot_lip_html = f"""
        <div style="margin: 0 {inset - 5}px; height: 4px; border-radius: 99px 99px 0 0;
          background: {'#5B142B' if dark else '#7D1D3B'}; position: relative; z-index: 3;"></div>
        """
    elif variant == "S3":
        inset = 14
        top_radius = 16
        slip_border = f"border: 0.8px solid {hairline}; border-bottom: none;"
        perforation_html = f"""
        <div style="margin-top:8px; border-top: 1px dashed {'rgba(255,255,255,0.16)' if dark else 'rgba(181,49,88,0.22)'};"></div>
        """
        slip_bottom_shadow = f"""
        <div style="position:absolute;left:0;right:0;bottom:0;height:10px;pointer-events:none;
          background:linear-gradient(to top, rgba(130,24,56,{'0.24' if dark else '0.09'}), transparent);"></div>
        """
    elif variant == "S4":
        inset = 12
        top_radius = 16
        slip_border = f"border: 0.8px solid {'rgba(214,78,117,0.22)' if dark else 'rgba(181,49,88,0.16)'}; border-bottom: none;"
        slip_bottom_shadow = f"""
        <div style="position:absolute;left:0;right:0;bottom:0;height:16px;pointer-events:none;
          background:linear-gradient(to top, rgba(110,20,48,{'0.34' if dark else '0.14'}), rgba(110,20,48,{'0.10' if dark else '0.04'}) 55%, transparent);"></div>
        """
        cta_top_rim = "box-shadow: inset 0 1px 0 rgba(255,255,255,0.26), 0 8px 18px rgba(181,49,88,0.18);"
    elif variant == "S5":
        inset = 14
        top_radius = 16
        slip_border = ""
        slip_bottom_shadow = ""
        cta_extra_shadow = "none"
    elif variant == "S6":
        inset = 14 if ipad else 12
        top_radius = 16
        slip_fill = (
            f"linear-gradient(175deg, rgba(181,49,88,{'0.16' if dark else '0.095'}) 0%, rgba(181,49,88,{'0.05' if dark else '0.025'}) 68%, {control} 100%)"
        )
        slip_border = f"border: 0.85px solid {'rgba(214,78,117,0.24)' if dark else 'rgba(181,49,88,0.16)'}; border-bottom: none;"
        slip_bottom_shadow = f"""
        <div style="position:absolute;left:0;right:0;bottom:0;height:16px;pointer-events:none;
          background:linear-gradient(to top, rgba(115,20,50,{'0.34' if dark else '0.14'}) 0%, rgba(115,20,50,{'0.10' if dark else '0.04'}) 52%, transparent 100%);"></div>
        """
        cta_top_rim = (
            f"box-shadow: inset 0 1.2px 0 rgba(255,255,255,{'0.22' if dark else '0.28'}), "
            f"0 8px 18px rgba(135,28,60,{'0.38' if dark else '0.17'});"
        )
        # Subtle recessed slot mouth line right inside the top rim of the CTA matching the slip width
        slot_lip_html = ""

    cta_slot_mouth = ""
    if variant == "S6":
        cta_slot_mouth = f"""
        <div style="position:absolute; top:0; left:{inset + 4}px; right:{inset + 4}px; height:3px;
          border-radius: 0 0 99px 99px;
          background: linear-gradient(90deg, transparent, rgba(58,8,24,{'0.46' if dark else '0.32'}) 14%, rgba(58,8,24,{'0.46' if dark else '0.32'}) 86%, transparent);
          pointer-events:none;"></div>
        """

    expanded_block = ""
    if expanded:
        expanded_block = f"""
        <div style="margin-top:10px; padding-top:10px; border-top: 0.8px solid {hairline}; display:grid; grid-template-columns: repeat(3, 1fr); gap:8px;">
          <div style="background:{surface}; border-radius:10px; padding:8px; border:0.6px solid {hairline};">
            <div style="font-size:11px; color:{text_secondary};">{t['cash']}</div>
            <div style="font-size:15px; font-weight:700; color:{text_primary}; direction:ltr; text-align:{'right' if is_rtl else 'left'};">1420.00</div>
          </div>
          <div style="background:{surface}; border-radius:10px; padding:8px; border:0.6px solid {hairline};">
            <div style="font-size:11px; color:{text_secondary};">{t['card']}</div>
            <div style="font-size:15px; font-weight:700; color:{text_primary}; direction:ltr; text-align:{'right' if is_rtl else 'left'};">960.00</div>
          </div>
          <div style="background:{surface}; border-radius:10px; padding:8px; border:0.6px solid {hairline};">
            <div style="font-size:11px; color:{text_secondary};">{t['credit']}</div>
            <div style="font-size:15px; font-weight:700; color:{accent}; direction:ltr; text-align:{'right' if is_rtl else 'left'};">0.00</div>
          </div>
        </div>
        """

    arrow = svg_icon("arrow_left" if is_rtl else "arrow_right", "#FFFFFF", 15)
    chev = svg_icon("chev_up" if expanded else "chev_down", accent, 14)

    register_assembly = f"""
    <div style="display:flex; flex-direction:column; gap:0;">
      <!-- Emerging Register Sales Slip -->
      <div style="position:relative; margin: 0 {inset}px; padding: 12px 13px {14 if variant in ('S4','S6') else 12}px;
        border-radius: {top_radius}px {top_radius}px 0 0;
        background: {slip_fill}; background-color: {control};
        {slip_border} overflow:hidden;">
        <div style="display:flex; align-items:flex-start; justify-content:space-between; gap:8px;">
          <div>
            <div style="font-size:14px; font-weight:700; color:{text_primary}; line-height:1.25;">{t['gross']}</div>
            <div style="font-size:12px; color:{text_secondary}; margin-top:2px;">{t['receipts']}</div>
          </div>
          <div style="width:30px; height:30px; border-radius:10px; background:{surface};
            display:flex; align-items:center; justify-content:center;
            border:0.6px solid {hairline}; flex-shrink:0;">{chev}</div>
        </div>
        <div style="font-size:32px; font-weight:700; color:{text_primary}; margin-top:6px; line-height:1.05;
          font-variant-numeric: tabular-nums; direction:ltr; text-align:{'right' if is_rtl else 'left'};">{t['amount']}</div>
        {expanded_block}
        {perforation_html}
        {slip_bottom_shadow}
      </div>
      {slot_lip_html}
      <!-- Anchoring Start-a-Sale Terminal CTA -->
      <div style="position:relative; z-index:2; border-radius:{cta_radius}px; padding:13px 14px;
        background:{cta_grad}; color:#FFFFFF; display:flex; align-items:center; gap:12px;
        min-height:76px; box-sizing:border-box;
        {cta_top_rim if cta_top_rim else f'box-shadow:{cta_extra_shadow};'}">
        {cta_slot_mouth}
        <div style="width:48px; height:48px; border-radius:15px; background:rgba(255,255,255,0.14);
          display:flex; align-items:center; justify-content:center; flex-shrink:0;">
          {svg_icon('barcode', '#FFFFFF', 28)}
        </div>
        <div style="flex:1; min-width:0;">
          <div style="font-size:24px; font-weight:700; line-height:1.15;">{t['cta']}</div>
          <div style="font-size:14px; opacity:0.94; margin-top:3px; line-height:1.2;">{t['cue']}</div>
          <div style="display:flex; align-items:center; gap:5px; font-size:12px; opacity:0.9; margin-top:4px;">
            {svg_icon('check', '#FFFFFF', 13)}
            <span>{t['ready']}</span>
          </div>
        </div>
        <div style="width:32px; height:32px; border-radius:999px; background:rgba(255,255,255,0.15);
          display:flex; align-items:center; justify-content:center; flex-shrink:0;">
          {arrow}
        </div>
      </div>
    </div>
    """

    supporting_html = f"""
    <div style="display:flex; align-items:center; justify-content:space-between; gap:10px;
      padding:0 12px; min-height:48px; border-radius:14px; background:{control};
      border:0.75px solid {hairline}; box-sizing:border-box;">
      <div style="font-size:15px; font-weight:700; color:{text_primary};">{t['more']}</div>
      <div style="display:flex; align-items:center; gap:8px;">
        <span style="font-size:13px; color:{text_secondary};">{t['avail']}</span>
        {svg_icon('chev_down', accent, 14)}
      </div>
    </div>
    """

    if ipad:
        body_inner = f"""
        <div style="display:grid; grid-template-columns: 1.15fr 0.85fr; gap:14px; align-items:start;">
          <div style="display:flex; flex-direction:column; gap:8px;">
            {register_assembly}
            <div style="display:inline-flex; align-items:center; gap:6px; padding:6px 10px; font-size:14px; font-weight:700; color:{accent};">
              {svg_icon('barcode', accent, 16)}
              <span>{t['quick']}</span>
            </div>
          </div>
          <div>{supporting_html}</div>
        </div>
        """
    else:
        body_inner = f"""
        <div style="display:flex; flex-direction:column; gap:12px;">
          {register_assembly}
          {supporting_html}
        </div>
        """

    return f"""<!DOCTYPE html>
<html dir="ltr">
<head><meta charset="utf-8"><style>
{FONTS_CSS}
* {{ box-sizing: border-box; margin: 0; padding: 0; font-family: 'Beiruti', -apple-system, BlinkMacSystemFont, sans-serif; }}
body {{ background: {bg}; }}
.screen {{
  position: fixed; top: 0; left: 0; width: {width}px; height: {height}px;
  background: {bg}; padding: 14px; direction: {dir_str};
  display: flex; flex-direction: column; gap: 10px;
}}
.tag {{
  align-self: flex-start; font-size: 11px; font-weight: 700; letter-spacing: 0.02em;
  color: {accent}; background: rgba(181,49,88,{'0.18' if dark else '0.10'});
  padding: 3px 10px; border-radius: 999px; direction: ltr;
}}
.deck {{
  background: {surface}; border-radius: 24px; padding: {18 if ipad else 13}px;
  border: 0.75px solid {hairline};
  display: flex; flex-direction: column; gap: 12px;
  box-shadow: 0 2px 10px rgba(0,0,0,{'0.22' if dark else '0.03'});
}}
</style></head>
<body>
<div class="screen">
  <div class="tag">{label}</div>
  <div class="deck">
    <div style="display:flex; align-items:center; justify-content:space-between; gap:8px;">
      <div>
        <div style="font-size:24px; font-weight:700; color:{text_primary}; line-height:1.15;">{t['title']}</div>
        <div style="display:flex; align-items:center; gap:5px; font-size:13px; color:{text_secondary}; margin-top:3px;">
          {svg_icon('building', text_secondary, 14)}
          <span>{t['branch']}</span>
        </div>
      </div>
      <div style="display:flex; align-items:center; gap:8px;">
        <div style="font-size:12px; color:{text_secondary};">{t['updated']}</div>
        <div style="width:42px; height:42px; border-radius:14px; background:{control};
          display:flex; align-items:center; justify-content:center; border:0.6px solid {hairline};">
          {svg_icon('refresh', accent, 17)}
        </div>
      </div>
    </div>
    {body_inner}
  </div>
</div>
</body></html>
"""


SPECS = [
    ("S1-flush-shadow-ar-light.png", "S1", "S1 · R1 · Flush Slip + Contact Shadow", "ar", False, False, False, 393, 445),
    ("S2-slot-collar-ar-light.png", "S2", "S2 · R1 · Recessed Slot Collar", "ar", False, False, False, 393, 445),
    ("S3-perforated-slip-ar-light.png", "S3", "S3 · R2 · Perforated Receipt Guide", "ar", False, False, False, 393, 445),
    ("S4-tapered-crown-ar-light.png", "S4", "S4 · R2 · Tactile Rim + Occlusion Depth", "ar", False, False, False, 393, 445),
    ("S5-minimal-control-ar-light.png", "S5", "S5 · R3 · Pure Geometry Control", "ar", False, False, False, 393, 445),
    ("S6-emerging-slip-ar-light.png", "S6", "S6 · R3 · Winner · Emerging Register Slip (AR Light)", "ar", False, False, False, 393, 445),
    ("S6-emerging-slip-ar-expanded.png", "S6", "S6 · Expanded Breakdown (AR Light)", "ar", False, True, False, 393, 520),
    ("S6-emerging-slip-ar-dark.png", "S6", "S6 · Emerging Register Slip (AR Dark)", "ar", True, False, False, 393, 445),
    ("S6-emerging-slip-en-light.png", "S6", "S6 · Emerging Register Slip (EN LTR)", "en", False, False, False, 393, 445),
    ("S6-emerging-slip-ipad-ar.png", "S6", "S6 · iPad Two-Column (AR Light)", "ar", False, False, True, 780, 420),
]

for fname, var, lbl, loc, dark, exp, ipad, w, h in SPECS:
    html = build_card_html(var, lbl, loc, dark, exp, ipad, w, h)
    render_html(html, OUT / fname, w, h)
    print(f"Rendered {fname} ({w*2}x{h*2})")
