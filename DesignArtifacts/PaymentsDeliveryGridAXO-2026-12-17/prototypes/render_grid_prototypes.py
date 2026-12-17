#!/usr/bin/env python3
"""Render same-viewport PNG prototypes for all 6 AXIOM OMEGA Admin Payments & Delivery grid mechanisms."""
import subprocess
from pathlib import Path
from PIL import Image

ROOT = Path("/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/Pure Pets Admin")
ART = ROOT / "DesignArtifacts/PaymentsDeliveryGridAXO-2026-12-17/prototypes"
FONTS = ROOT / "PurePetsAdmin/Resourses"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
ART.mkdir(parents=True, exist_ok=True)

FONT_CSS = f"""
@font-face {{ font-family:'Beiruti'; src:url('file://{FONTS}/Beiruti-Regular.ttf') format('truetype'); font-weight:400; }}
@font-face {{ font-family:'Beiruti'; src:url('file://{FONTS}/Beiruti-Medium.ttf') format('truetype'); font-weight:500; }}
@font-face {{ font-family:'Beiruti'; src:url('file://{FONTS}/Beiruti-Bold.ttf') format('truetype'); font-weight:700; }}
"""

THEMES = {
    "light": {
        "bg": "#F8F8F9", "surface": "#FFFFFF", "elevated": "#FFFDFC",
        "porcelain": "#F7F1ED", "hairline": "#EEDDE3",
        "text": "#2A1D21", "textSec": "#75666B",
        "primary": "#CB2654", "primarySoft": "rgba(203,38,84,0.10)",
        "em": "#14916E", "emSoft": "rgba(20,145,110,0.12)", "emWash": "rgba(20,145,110,0.06)", "emInk": "#0F7A5B",
        "bl": "#248AFA", "blSoft": "rgba(36,138,250,0.12)", "blWash": "rgba(36,138,250,0.06)", "blInk": "#166FD1",
        "am": "#F58C1F", "amSoft": "rgba(245,140,31,0.13)", "amWash": "rgba(245,140,31,0.06)", "amInk": "#C46A0B",
        "shadow": "0 4px 16px rgba(42,29,33,0.04)",
    },
    "dark": {
        "bg": "#0E0B0C", "surface": "#171214", "elevated": "#21191C",
        "porcelain": "#2B2024", "hairline": "#3B2D32",
        "text": "#FFF8FA", "textSec": "#C2B4B9",
        "primary": "#E05A7E", "primarySoft": "rgba(224,90,126,0.16)",
        "em": "#2BC294", "emSoft": "rgba(43,194,148,0.17)", "emWash": "rgba(43,194,148,0.09)", "emInk": "#4CE0B3",
        "bl": "#52A5FF", "blSoft": "rgba(82,165,255,0.17)", "blWash": "rgba(82,165,255,0.09)", "blInk": "#7AB9FF",
        "am": "#FFA748", "amSoft": "rgba(255,167,72,0.18)", "amWash": "rgba(255,167,72,0.09)", "amInk": "#FFBE73",
        "shadow": "0 6px 18px rgba(0,0,0,0.34)",
    },
}

STRINGS = {
    "ar": {
        "dir": "rtl",
        "eyebrow": "الإدارة",
        "title": "المدفوعات والتوصيل",
        "detail": "إدارة المدفوعات وشركات التوصيل وتجهيز الطلبات من مكان واحد.",
        "pTitle": "إدارة المدفوعات", "pSub": "عمليات QIB، التحصيل، وتدقيق العمليات",
        "dTitle": "شركات التوصيل", "dSub": "طلبات شركات التوصيل وتعيين السائقين",
        "fTitle": "طلبات التنفيذ", "fSub": "تجهيز الطلبات وإدارة تنفيذها",
        "live": "مباشر",
    },
    "en": {
        "dir": "ltr",
        "eyebrow": "MANAGEMENT",
        "title": "Payments & Delivery",
        "detail": "Manage payments, delivery companies, and fulfillment from one place.",
        "pTitle": "Payment Management", "pSub": "Transactions, settlement, and auditing",
        "dTitle": "Delivery companies", "dSub": "Company delivery queues and driver assignments",
        "fTitle": "Fulfillment Orders", "fSub": "Prepare orders and manage fulfillment",
        "live": "Live",
    },
}

SVG_CARD = '<svg viewBox="0 0 24 24" width="20" height="20" fill="currentColor"><rect x="2" y="5" width="20" height="14" rx="3" opacity="0.25"/><rect x="2" y="5" width="20" height="14" rx="3" fill="none" stroke="currentColor" stroke-width="2"/><path d="M2 10h20" stroke="currentColor" stroke-width="2.2"/><rect x="5" y="14" width="5" height="2" rx="1"/></svg>'
SVG_TRUCK = '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M1 3h13v13H1z"/><path d="M14 8h4l4 4v4h-8V8z"/><circle cx="5.5" cy="18" r="2"/><circle cx="17.5" cy="18" r="2"/></svg>'
SVG_BOX = '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 2l9 4.5v11L12 22l-9-4.5v-11L12 2z"/><path d="M12 22V11.5"/><path d="M21 6.5L12 11.5 3 6.5"/></svg>'
SVG_CHEV_RTL = '<svg viewBox="0 0 24 24" width="13" height="13" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M15 6l-6 6 6 6"/></svg>'
SVG_CHEV_LTR = '<svg viewBox="0 0 24 24" width="13" height="13" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M9 6l6 6-6 6"/></svg>'

def header_html(t, s, tag):
    return f"""
    <div style="display:flex;align-items:flex-start;justify-content:space-between;gap:10px;margin-bottom:12px;">
      <div style="display:flex;align-items:center;gap:10px;flex:1;">
        <div style="width:40px;height:40px;border-radius:14px;background:{t['primarySoft']};color:{t['primary']};display:flex;align-items:center;justify-content:center;flex-shrink:0;">{SVG_CARD}</div>
        <div style="flex:1;">
          <div style="font-size:12px;font-weight:700;color:{t['primary']};line-height:1.1;">{s['eyebrow']}</div>
          <div style="font-size:24px;font-weight:700;color:{t['text']};line-height:1.12;">{s['title']}</div>
        </div>
      </div>
      <span style="font-family:-apple-system,sans-serif;font-size:10px;font-weight:700;color:{t['textSec']};background:{t['surface']};border:1px solid {t['hairline']};padding:2px 7px;border-radius:999px;">{tag}</span>
    </div>
    <div style="font-size:14px;color:{t['textSec']};margin:-6px 0 13px;line-height:1.3;">{s['detail']}</div>
    """

def badge_pill(val, color_ink, color_soft, is_live=False, live_text="Live"):
    if val is not None and val > 0:
        return f"""<span style="font-family:-apple-system,sans-serif;font-variant-numeric:tabular-nums;font-size:15px;font-weight:800;color:{color_ink};background:{color_soft};padding:3px 10px;min-width:34px;text-align:center;border-radius:999px;display:inline-flex;align-items:center;justify-content:center;">{val}</span>"""
    if is_live:
        return f"""<span style="font-size:11px;font-weight:700;color:{color_ink};background:{color_soft};padding:3px 8px;border-radius:999px;display:inline-flex;align-items:center;gap:4px;"><span style="width:6px;height:6px;border-radius:3px;background:{color_ink};display:inline-block;"></span>{live_text}</span>"""
    return ""

# G1: Equal 3-Column Operations Triptych
def body_g1(t, s, chev):
    cards = [
        (s["pTitle"], SVG_CARD, 15, t["em"], t["emSoft"], t["emInk"]),
        (s["dTitle"], SVG_TRUCK, 6, t["bl"], t["blSoft"], t["blInk"]),
        (s["fTitle"], SVG_BOX, 4, t["am"], t["amSoft"], t["amInk"]),
    ]
    tiles = ""
    for title, icon, cnt, col, soft, ink in cards:
        tiles += f"""
        <div style="background:{t['surface']};border:1px solid {t['hairline']};border-radius:20px;padding:12px 10px;box-shadow:{t['shadow']};display:flex;flex-direction:column;justify-content:space-between;min-height:132px;">
          <div style="display:flex;align-items:center;justify-content:space-between;gap:4px;">
            <div style="width:36px;height:36px;border-radius:12px;background:{soft};color:{col};display:flex;align-items:center;justify-content:center;">{icon}</div>
            {badge_pill(cnt, ink, soft)}
          </div>
          <div style="margin-top:12px;display:flex;align-items:flex-end;justify-content:space-between;gap:4px;">
            <div style="font-size:15px;font-weight:700;line-height:1.18;color:{t['text']};">{title}</div>
            <span style="color:{t['textSec']};flex-shrink:0;">{chev}</span>
          </div>
        </div>
        """
    return f"""<div style="display:grid;grid-template-columns:1fr 1fr 1fr;gap:9px;">{tiles}</div>"""

# G2: Asymmetric 1 + 2 Bento (Plain)
def body_g2(t, s, chev):
    return f"""
    <div style="display:flex;flex-direction:column;gap:10px;">
      <div style="background:{t['surface']};border:1px solid {t['hairline']};border-radius:20px;padding:14px;box-shadow:{t['shadow']};display:flex;align-items:center;gap:12px;">
        <div style="width:44px;height:44px;border-radius:14px;background:{t['emSoft']};color:{t['em']};display:flex;align-items:center;justify-content:center;flex-shrink:0;">{SVG_CARD}</div>
        <div style="flex:1;min-width:0;">
          <div style="font-size:17px;font-weight:700;color:{t['text']};">{s['pTitle']}</div>
          <div style="font-size:13px;color:{t['textSec']};margin-top:1px;">{s['pSub']}</div>
        </div>
        {badge_pill(15, t['emInk'], t['emSoft'])}
        <span style="color:{t['textSec']};">{chev}</span>
      </div>
      <div style="display:grid;grid-template-columns:1fr 1fr;gap:10px;">
        <div style="background:{t['surface']};border:1px solid {t['hairline']};border-radius:20px;padding:13px;box-shadow:{t['shadow']};display:flex;flex-direction:column;gap:10px;">
          <div style="display:flex;align-items:center;justify-content:space-between;">
            <div style="width:38px;height:38px;border-radius:12px;background:{t['blSoft']};color:{t['bl']};display:flex;align-items:center;justify-content:center;">{SVG_TRUCK}</div>
            {badge_pill(6, t['blInk'], t['blSoft'])}
          </div>
          <div>
            <div style="font-size:16px;font-weight:700;color:{t['text']};">{s['dTitle']}</div>
            <div style="font-size:12px;color:{t['textSec']};line-height:1.25;margin-top:2px;">{s['dSub']}</div>
          </div>
        </div>
        <div style="background:{t['surface']};border:1px solid {t['hairline']};border-radius:20px;padding:13px;box-shadow:{t['shadow']};display:flex;flex-direction:column;gap:10px;">
          <div style="display:flex;align-items:center;justify-content:space-between;">
            <div style="width:38px;height:38px;border-radius:12px;background:{t['amSoft']};color:{t['am']};display:flex;align-items:center;justify-content:center;">{SVG_BOX}</div>
            {badge_pill(4, t['amInk'], t['amSoft'])}
          </div>
          <div>
            <div style="font-size:16px;font-weight:700;color:{t['text']};">{s['fTitle']}</div>
            <div style="font-size:12px;color:{t['textSec']};line-height:1.25;margin-top:2px;">{s['fSub']}</div>
          </div>
        </div>
      </div>
    </div>
    """

# G3: Unified Porcelain 3-Column KPI Telemetry Tray
def body_g3(t, s, chev):
    cols = [
        (s["pTitle"], SVG_CARD, 15, t["em"], t["emSoft"], t["emInk"]),
        (s["dTitle"], SVG_TRUCK, 6, t["bl"], t["blSoft"], t["blInk"]),
        (s["fTitle"], SVG_BOX, 4, t["am"], t["amSoft"], t["amInk"]),
    ]
    cells = ""
    for idx, (title, icon, cnt, col, soft, ink) in enumerate(cols):
        border = f"border-inline-start:1px solid {t['hairline']};" if idx > 0 else ""
        cells += f"""
        <div style="padding:14px 10px;display:flex;flex-direction:column;align-items:center;text-align:center;gap:6px;{border}">
          <div style="width:36px;height:36px;border-radius:12px;background:{soft};color:{col};display:flex;align-items:center;justify-content:center;">{icon}</div>
          <div style="font-family:-apple-system,sans-serif;font-variant-numeric:tabular-nums;font-size:24px;font-weight:800;color:{t['text']};line-height:1.05;">{cnt}</div>
          <div style="font-size:13px;font-weight:700;color:{t['textSec']};line-height:1.18;">{title}</div>
          <div style="width:24px;height:3px;border-radius:2px;background:{col};opacity:0.75;margin-top:2px;"></div>
        </div>
        """
    return f"""<div style="background:{t['surface']};border:1px solid {t['hairline']};border-radius:22px;box-shadow:{t['shadow']};display:grid;grid-template-columns:1fr 1fr 1fr;overflow:hidden;">{cells}</div>"""

# G4: Split L-Mosaic (Tall Leading + 2 Stacked Trailing)
def body_g4(t, s, chev):
    return f"""
    <div style="display:grid;grid-template-columns:0.95fr 1.15fr;gap:10px;">
      <div style="background:linear-gradient(160deg,{t['emWash']},{t['surface']} 65%);border:1px solid {t['hairline']};border-radius:20px;padding:14px;box-shadow:{t['shadow']};display:flex;flex-direction:column;justify-content:space-between;">
        <div style="display:flex;align-items:center;justify-content:space-between;">
          <div style="width:42px;height:42px;border-radius:13px;background:{t['emSoft']};color:{t['em']};display:flex;align-items:center;justify-content:center;">{SVG_CARD}</div>
          <span style="color:{t['textSec']};">{chev}</span>
        </div>
        <div style="margin-top:14px;">
          <div style="font-family:-apple-system,sans-serif;font-size:28px;font-weight:800;color:{t['emInk']};line-height:1;">15</div>
          <div style="font-size:16px;font-weight:700;color:{t['text']};margin-top:4px;">{s['pTitle']}</div>
          <div style="font-size:12px;color:{t['textSec']};line-height:1.25;margin-top:2px;">{s['pSub']}</div>
        </div>
      </div>
      <div style="display:flex;flex-direction:column;gap:10px;">
        <div style="background:{t['surface']};border:1px solid {t['hairline']};border-radius:18px;padding:12px;box-shadow:{t['shadow']};display:flex;align-items:center;gap:10px;flex:1;">
          <div style="width:36px;height:36px;border-radius:11px;background:{t['blSoft']};color:{t['bl']};display:flex;align-items:center;justify-content:center;flex-shrink:0;">{SVG_TRUCK}</div>
          <div style="flex:1;min-width:0;">
            <div style="font-size:15px;font-weight:700;color:{t['text']};">{s['dTitle']}</div>
            <div style="font-size:11px;color:{t['textSec']};">{s['dSub']}</div>
          </div>
          {badge_pill(6, t['blInk'], t['blSoft'])}
        </div>
        <div style="background:{t['surface']};border:1px solid {t['hairline']};border-radius:18px;padding:12px;box-shadow:{t['shadow']};display:flex;align-items:center;gap:10px;flex:1;">
          <div style="width:36px;height:36px;border-radius:11px;background:{t['amSoft']};color:{t['am']};display:flex;align-items:center;justify-content:center;flex-shrink:0;">{SVG_BOX}</div>
          <div style="flex:1;min-width:0;">
            <div style="font-size:15px;font-weight:700;color:{t['text']};">{s['fTitle']}</div>
            <div style="font-size:11px;color:{t['textSec']};">{s['fSub']}</div>
          </div>
          {badge_pill(4, t['amInk'], t['amSoft'])}
        </div>
      </div>
    </div>
    """

# G5: Conventional 2-Column Square Grid Control (Shows Orphan Problem)
def body_g5(t, s, chev):
    items = [
        (s["pTitle"], s["pSub"], SVG_CARD, 15, t["em"], t["emSoft"]),
        (s["dTitle"], s["dSub"], SVG_TRUCK, 6, t["bl"], t["blSoft"]),
        (s["fTitle"], s["fSub"], SVG_BOX, 4, t["am"], t["amSoft"]),
    ]
    tiles = ""
    for title, sub, icon, cnt, col, soft in items:
        tiles += f"""
        <div style="background:{t['surface']};border:1px solid {t['hairline']};border-radius:18px;padding:12px;display:flex;flex-direction:column;gap:8px;">
          <div style="display:flex;align-items:center;justify-content:space-between;">
            <div style="width:36px;height:36px;border-radius:10px;background:{soft};color:{col};display:flex;align-items:center;justify-content:center;">{icon}</div>
            <span style="font-family:-apple-system,sans-serif;font-weight:700;font-size:14px;color:{t['text']};">{cnt}</span>
          </div>
          <div style="font-size:15px;font-weight:700;color:{t['text']};">{title}</div>
          <div style="font-size:12px;color:{t['textSec']};line-height:1.22;">{sub}</div>
        </div>
        """
    return f"""<div style="display:grid;grid-template-columns:1fr 1fr;gap:10px;">{tiles}</div>"""

# G6: Pure Pets Adaptive Command Bento Grid (Signature Synthesis)
def body_g6(t, s, chev, count_items=3, quiet=False, tablet=False):
    c_p = None if quiet else 15
    c_d = None if quiet else 6
    c_f = None if quiet else 4

    def tile_card(title, sub, icon, cnt, col, soft, wash, ink, wide=False):
        b_col = f"{col}38" if (cnt and cnt > 0) else t["hairline"]
        if wide:
            return f"""
            <div style="background:linear-gradient(135deg,{wash} 0%,{t['surface']} 58%);border:1px solid {b_col};border-radius:21px;padding:14px 15px;box-shadow:{t['shadow']};display:flex;align-items:center;gap:12px;position:relative;overflow:hidden;">
              <div style="width:46px;height:46px;border-radius:15px;background:{soft};border:1px solid {col}28;color:{col};display:flex;align-items:center;justify-content:center;flex-shrink:0;">{icon}</div>
              <div style="flex:1;min-width:0;">
                <div style="font-size:17px;font-weight:700;color:{t['text']};line-height:1.18;">{title}</div>
                <div style="font-size:13px;color:{t['textSec']};line-height:1.28;margin-top:2px;">{sub}</div>
              </div>
              <div style="display:flex;align-items:center;gap:7px;flex-shrink:0;">
                {badge_pill(cnt, ink, soft, is_live=quiet, live_text=s['live'])}
                <span style="color:{t['textSec']};opacity:0.85;">{chev}</span>
              </div>
            </div>
            """
        return f"""
        <div style="background:linear-gradient(160deg,{wash} 0%,{t['surface']} 52%);border:1px solid {b_col};border-radius:21px;padding:13px 13px 12px;box-shadow:{t['shadow']};display:flex;flex-direction:column;justify-content:space-between;min-height:132px;position:relative;overflow:hidden;">
          <div style="display:flex;align-items:center;justify-content:space-between;gap:6px;">
            <div style="width:40px;height:40px;border-radius:13px;background:{soft};border:1px solid {col}28;color:{col};display:flex;align-items:center;justify-content:center;flex-shrink:0;">{icon}</div>
            {badge_pill(cnt, ink, soft, is_live=quiet, live_text=s['live'])}
          </div>
          <div style="margin-top:11px;">
            <div style="display:flex;align-items:center;justify-content:space-between;gap:4px;">
              <div style="font-size:16px;font-weight:700;color:{t['text']};line-height:1.18;">{title}</div>
              <span style="color:{t['textSec']};opacity:0.8;flex-shrink:0;">{chev}</span>
            </div>
            <div style="font-size:12.5px;color:{t['textSec']};line-height:1.28;margin-top:3px;">{sub}</div>
          </div>
        </div>
        """

    p_card = tile_card(s["pTitle"], s["pSub"], SVG_CARD, c_p, t["em"], t["emSoft"], t["emWash"], t["emInk"], wide=(not tablet and count_items in (1, 3)))
    d_card = tile_card(s["dTitle"], s["dSub"], SVG_TRUCK, c_d, t["bl"], t["blSoft"], t["blWash"], t["blInk"], wide=False)
    f_card = tile_card(s["fTitle"], s["fSub"], SVG_BOX, c_f, t["am"], t["amSoft"], t["amWash"], t["amInk"], wide=False)

    if tablet:
        return f"""<div style="display:grid;grid-template-columns:1fr 1fr 1fr;gap:12px;">{p_card}{d_card}{f_card}</div>"""
    if count_items == 2:
        p_half = tile_card(s["pTitle"], s["pSub"], SVG_CARD, c_p, t["em"], t["emSoft"], t["emWash"], t["emInk"], wide=False)
        return f"""<div style="display:grid;grid-template-columns:1fr 1fr;gap:10px;">{p_half}{d_card}</div>"""
    return f"""
    <div style="display:flex;flex-direction:column;gap:10px;">
      {p_card}
      <div style="display:grid;grid-template-columns:1fr 1fr;gap:10px;">
        {d_card}
        {f_card}
      </div>
    </div>
    """

def wrap(content, t, s, width=393, height=430, tag=""):
    return f"""<!DOCTYPE html>
<html dir="ltr"><head><meta charset="utf-8"/><style>
{FONT_CSS}
*{{box-sizing:border-box;margin:0;padding:0;}}
html,body{{width:{max(width+60,520)}px;height:{height+40}px;background:{t['bg']};font-family:'Beiruti',-apple-system,sans-serif;-webkit-font-smoothing:antialiased;}}
.stage{{position:fixed;top:0;left:0;width:{width}px;padding:18px 18px 20px;direction:{s['dir']};background:{t['bg']};}}
</style></head><body>
<div class="stage">
  {header_html(t, s, tag)}
  {content}
</div>
</body></html>"""

JOBS = [
    ("G1-3col-triptych-ar-light", lambda: wrap(body_g1(THEMES["light"], STRINGS["ar"], SVG_CHEV_RTL), THEMES["light"], STRINGS["ar"], 393, 300, "G1 · R1"), 393, 300),
    ("G2-bento-plain-ar-light", lambda: wrap(body_g2(THEMES["light"], STRINGS["ar"], SVG_CHEV_RTL), THEMES["light"], STRINGS["ar"], 393, 380, "G2 · R1"), 393, 380),
    ("G3-kpi-tray-ar-light", lambda: wrap(body_g3(THEMES["light"], STRINGS["ar"], SVG_CHEV_RTL), THEMES["light"], STRINGS["ar"], 393, 300, "G3 · R2"), 393, 300),
    ("G4-split-mosaic-ar-light", lambda: wrap(body_g4(THEMES["light"], STRINGS["ar"], SVG_CHEV_RTL), THEMES["light"], STRINGS["ar"], 393, 340, "G4 · R2"), 393, 340),
    ("G5-2col-control-ar-light", lambda: wrap(body_g5(THEMES["light"], STRINGS["ar"], SVG_CHEV_RTL), THEMES["light"], STRINGS["ar"], 393, 410, "G5 · R3 Control"), 393, 410),
    ("G6-command-bento-ar-light", lambda: wrap(body_g6(THEMES["light"], STRINGS["ar"], SVG_CHEV_RTL), THEMES["light"], STRINGS["ar"], 393, 380, "G6 · R3"), 393, 380),
    ("G6-command-bento-ar-dark", lambda: wrap(body_g6(THEMES["dark"], STRINGS["ar"], SVG_CHEV_RTL), THEMES["dark"], STRINGS["ar"], 393, 380, "G6 · Dark"), 393, 380),
    ("G6-command-bento-en-light", lambda: wrap(body_g6(THEMES["light"], STRINGS["en"], SVG_CHEV_LTR), THEMES["light"], STRINGS["en"], 393, 380, "G6 · EN"), 393, 380),
    ("G6-command-bento-2items-ar", lambda: wrap(body_g6(THEMES["light"], STRINGS["ar"], SVG_CHEV_RTL, count_items=2), THEMES["light"], STRINGS["ar"], 393, 300, "G6 · 2-Item RBAC"), 393, 300),
    ("G6-command-bento-ipad-3col", lambda: wrap(body_g6(THEMES["light"], STRINGS["ar"], SVG_CHEV_RTL, tablet=True), THEMES["light"], STRINGS["ar"], 760, 290, "G6 · iPad 3-Col"), 760, 290),
]

for name, fn, w, h in JOBS:
    hp = ART / f"{name}.html"
    rp = ART / f"{name}.raw.png"
    pp = ART / f"{name}.png"
    hp.write_text(fn(), encoding="utf-8")
    subprocess.run([
        CHROME, "--headless=new", "--no-sandbox", "--disable-gpu", "--disable-dev-shm-usage",
        "--no-first-run", "--no-default-browser-check", "--user-data-dir=/tmp/chrome-axo-admin-grid",
        "--hide-scrollbars", f"--window-size={max(w+60,520)},{h+40}", "--force-device-scale-factor=2",
        f"--screenshot={rp}", f"file://{hp}"
    ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    with Image.open(rp) as im:
        im.crop((0, 0, w*2, h*2)).save(pp)
    rp.unlink(missing_ok=True)
    print(f"Rendered {pp.name} ({w*2}x{h*2})")
