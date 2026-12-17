#!/usr/bin/env python3
"""Render same-viewport PNG prototypes for all 6 AXIOM OMEGA Payment Management mechanisms + P6 matrix."""
import subprocess
from pathlib import Path
from PIL import Image

ROOT = Path("/Users/mohammedahmed/Desktop/PurePets/PurePetsProjects/Pure Pets Admin")
ART = ROOT / "DesignArtifacts/PaymentManagementAXO-2026-12-17/prototypes"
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
        "bg": "#F8F8F9", "surface": "#FFFFFF", "elevated": "#FFFDFC", "porcelain": "#F7F1ED",
        "hairline": "#EEDDE3", "hairSoft": "rgba(238,221,227,0.75)",
        "text": "#2A1D21", "textSec": "#75666B",
        "primary": "#CB2654", "primarySoft": "rgba(203,38,84,0.10)", "primaryInk": "#B01D46",
        "warn": "#E07A00", "warnSoft": "rgba(245,140,31,0.13)",
        "info": "#166FD1", "infoSoft": "rgba(36,138,250,0.12)",
        "ok": "#0F7A5B", "okSoft": "rgba(20,145,110,0.12)",
        "err": "#C92A3E", "errSoft": "rgba(201,42,62,0.11)",
        "shadow": "0 4px 14px rgba(42,29,33,0.04)",
    },
    "dark": {
        "bg": "#0E0B0C", "surface": "#171214", "elevated": "#21191C", "porcelain": "#2B2024",
        "hairline": "#3B2D32", "hairSoft": "rgba(59,45,50,0.90)",
        "text": "#FFF8FA", "textSec": "#C2B4B9",
        "primary": "#CB2654", "primarySoft": "rgba(224,90,126,0.18)", "primaryInk": "#E05A7E",
        "warn": "#FFAA44", "warnSoft": "rgba(255,170,68,0.18)",
        "info": "#5CA9FF", "infoSoft": "rgba(92,169,255,0.18)",
        "ok": "#34D399", "okSoft": "rgba(52,211,153,0.17)",
        "err": "#FF6B7B", "errSoft": "rgba(255,107,123,0.18)",
        "shadow": "0 6px 18px rgba(0,0,0,0.34)",
    },
}

STRINGS = {
    "en": {
        "dir": "ltr", "title": "Payment Management", "sub": "Command Center Payments Workspace",
        "loaded": "Loaded", "pending": "Pending", "processing": "Processing",
        "search": "Search order, user, payment method", "allDates": "All",
        "chips": ["All", "Pending", "Paid", "Processing", "Shipped", "Delivered", "Failed"],
        "cod": "Cash", "qib": "QIB", "openReq": "Open request",
        "orders": [
            ("#PP-261217-KQJZET", "Pure Pets User", "QAR 70.00", "Pending", "warn", "Cash", "حقنه تاكيل يدوي", "18m ago", False),
            ("#PP-261217-5JVSKS", "Pure Pets User", "QAR 75.00", "Pending", "warn", "Cash", "طقم مستلزمات حيوانات مخصص", "50m ago", True),
            ("#PP-261217-DC6CCE", "Sara Al-Mansoor", "QAR 140.00", "Paid", "ok", "QIB", "Royal Canin Persian Adult 2kg", "2h ago", False),
            ("#PP-261217-9KM2QT", "Khalid Hassan", "QAR 215.00", "Processing", "info", "QIB", "Cat Carrier Deluxe · Litter Box", "3h ago", False),
        ],
    },
    "ar": {
        "dir": "rtl", "title": "إدارة المدفوعات", "sub": "مساحة مدفوعات مركز القيادة",
        "loaded": "المحملة", "pending": "معلق", "processing": "قيد المعالجة",
        "search": "ابحث برقم الطلب أو المستخدم أو طريقة الدفع", "allDates": "الكل",
        "chips": ["الكل", "معلق", "مدفوع", "قيد المعالجة", "تم الشحن", "تم التسليم", "فشل"],
        "cod": "نقدًا", "qib": "QIB", "openReq": "طلب مفتوح",
        "orders": [
            ("#PP-261217-KQJZET", "مستخدم بيور بيتس", "70.00 QAR", "معلق", "warn", "نقدًا", "حقنه تاكيل يدوي", "منذ ١٨ د", False),
            ("#PP-261217-5JVSKS", "مستخدم بيور بيتس", "75.00 QAR", "معلق", "warn", "نقدًا", "طقم مستلزمات حيوانات مخصص", "منذ ٥٠ د", True),
            ("#PP-261217-DC6CCE", "سارة المنصور", "140.00 QAR", "مدفوع", "ok", "QIB", "طعام قطط رويال كانين ٢ كجم", "منذ ساعتين", False),
            ("#PP-261217-9KM2QT", "خالد حسن", "215.00 QAR", "قيد المعالجة", "info", "QIB", "حقيبة نقل قطط فاخرة", "منذ ٣ س", False),
        ],
    },
}

SVG_BACK = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M19 12H5"/><path d="M12 19l-7-7 7-7"/></svg>'
SVG_BACK_RTL = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14"/><path d="M12 5l7 7-7 7"/></svg>'
SVG_REFRESH = '<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a9 9 0 1 1-2.6-6.3"/><path d="M21 3v6h-6"/></svg>'
SVG_SEARCH = '<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><circle cx="11" cy="11" r="7"/><path d="M20 20l-3.6-3.6"/></svg>'
SVG_CAL = '<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="5" width="18" height="16" rx="3"/><path d="M16 3v4M8 3v4M3 10h18"/></svg>'
SVG_CASH = '<svg viewBox="0 0 24 24" width="17" height="17" fill="none" stroke="currentColor" stroke-width="2"><rect x="2" y="6" width="20" height="12" rx="2.5"/><circle cx="12" cy="12" r="2.6"/></svg>'
SVG_CARD = '<svg viewBox="0 0 24 24" width="17" height="17" fill="none" stroke="currentColor" stroke-width="2"><rect x="2" y="5" width="20" height="14" rx="2.5"/><path d="M2 10h20"/><path d="M6 15h4"/></svg>'
SVG_CLOCK = '<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></svg>'
SVG_SYNC = '<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 12a9 9 0 0 0-15.5-6.3L3 8m0-5v5h5M3 12a9 9 0 0 0 15.5 6.3L21 16m0 5v-5h-5"/></svg>'
SVG_STACK = '<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="2"><rect x="3" y="4" width="18" height="6" rx="2"/><rect x="3" y="14" width="18" height="6" rx="2"/></svg>'
SVG_CHEV_LTR = '<svg viewBox="0 0 24 24" width="12" height="12" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M9 6l6 6-6 6"/></svg>'
SVG_CHEV_RTL = '<svg viewBox="0 0 24 24" width="12" height="12" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M15 6l-6 6 6 6"/></svg>'

def status_bar(t, w=393):
    return f"""
    <div style="height:44px;display:flex;align-items:center;justify-content:space-between;padding:10px 24px 2px;font-family:-apple-system,sans-serif;font-weight:700;font-size:14px;color:{t['text']};direction:ltr;flex-shrink:0;">
      <span>8:56</span>
      <div style="display:flex;align-items:center;gap:6px;font-size:11px;">
        <span>•••</span><span>Wi-Fi</span>
        <span style="background:#34C759;color:#fff;padding:1px 6px;border-radius:6px;">100</span>
      </div>
    </div>
    """

def nav_bar(t, s, tag):
    back = SVG_BACK_RTL if s["dir"] == "rtl" else SVG_BACK
    return f"""
    <div style="display:flex;align-items:center;justify-content:space-between;padding:6px 18px 10px;gap:10px;flex-shrink:0;">
      <div style="width:40px;height:40px;border-radius:13px;background:{t['surface']};border:1px solid {t['hairline']};display:flex;align-items:center;justify-content:center;color:{t['text']};box-shadow:{t['shadow']};">{back}</div>
      <div style="flex:1;min-width:0;">
        <div style="font-size:20px;font-weight:700;line-height:1.12;color:{t['text']};">{s['title']}</div>
        <div style="font-size:12px;color:{t['textSec']};line-height:1.15;">{s['sub']}</div>
      </div>
      <span style="font-family:-apple-system,sans-serif;font-size:10px;font-weight:700;color:{t['textSec']};background:{t['surface']};border:1px solid {t['hairline']};padding:2px 6px;border-radius:999px;">{tag}</span>
      <div style="width:40px;height:40px;border-radius:13px;background:{t['surface']};border:1px solid {t['hairline']};display:flex;align-items:center;justify-content:center;color:{t['text']};box-shadow:{t['shadow']};">{SVG_REFRESH}</div>
    </div>
    """

def tone_colors(t, tone):
    if tone == "ok": return t["ok"], t["okSoft"]
    if tone == "info": return t["info"], t["infoSoft"]
    if tone == "err": return t["err"], t["errSoft"]
    return t["warn"], t["warnSoft"]

def kpi_tray(t, s, active="all"):
    cols = [
        ("all", s["loaded"], "20", SVG_STACK, t["primaryInk"], t["primarySoft"]),
        ("pending", s["pending"], "5", SVG_CLOCK, t["warn"], t["warnSoft"]),
        ("processing", s["processing"], "1", SVG_SYNC, t["info"], t["infoSoft"]),
    ]
    cells = ""
    for i, (key, label, val, icon, col, soft) in enumerate(cols):
        sel = (key == active)
        b_left = f"border-inline-start:1px solid {t['hairSoft']};" if i > 0 else ""
        bg = f"background:{soft};" if sel else ""
        bar_op = "0.95" if sel else "0.35"
        cells += f"""
        <div style="padding:10px 8px 9px;display:flex;flex-direction:column;align-items:center;gap:4px;{b_left}{bg}">
          <div style="display:flex;align-items:center;gap:6px;">
            <div style="width:28px;height:28px;border-radius:9px;background:{soft};color:{col};display:flex;align-items:center;justify-content:center;">{icon}</div>
            <span style="font-family:-apple-system,sans-serif;font-variant-numeric:tabular-nums;font-size:21px;font-weight:800;color:{t['text']};line-height:1;">{val}</span>
          </div>
          <div style="font-size:12px;font-weight:700;color:{col if sel else t['textSec']};">{label}</div>
          <div style="width:24px;height:3px;border-radius:2px;background:{col};opacity:{bar_op};"></div>
        </div>
        """
    return f"""<div style="margin:0 18px;background:{t['surface']};border:1px solid {t['hairline']};border-radius:19px;box-shadow:{t['shadow']};display:grid;grid-template-columns:1fr 1fr 1fr;overflow:hidden;">{cells}</div>"""

def search_date_row(t, s):
    return f"""
    <div style="display:flex;align-items:center;gap:8px;padding:0 18px;">
      <div style="flex:1;height:42px;background:{t['surface']};border:1px solid {t['hairline']};border-radius:13px;padding:0 12px;display:flex;align-items:center;gap:8px;color:{t['textSec']};font-size:13px;min-width:0;">
        <span style="flex-shrink:0;">{SVG_SEARCH}</span>
        <span style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">{s['search']}</span>
      </div>
      <div style="height:42px;padding:0 12px;background:{t['surface']};border:1px solid {t['hairline']};border-radius:13px;display:flex;align-items:center;gap:6px;color:{t['text']};font-size:13px;font-weight:700;flex-shrink:0;">
        {SVG_CAL}<span>{s['allDates']}</span>
      </div>
    </div>
    """

def chip_rail(t, s, active_idx=0):
    chips = ""
    for idx, c in enumerate(s["chips"]):
        sel = idx == active_idx
        bg = t["primary"] if sel else t["surface"]
        fg = "#fff" if sel else t["textSec"]
        bd = t["primary"] if sel else t["hairline"]
        chips += f"""<span style="padding:6px 13px;border-radius:999px;background:{bg};color:{fg};border:1px solid {bd};font-size:12.5px;font-weight:700;white-space:nowrap;flex-shrink:0;">{c}</span>"""
    return f"""<div style="display:flex;align-items:center;gap:6px;padding:0 18px;overflow:hidden;">{chips}</div>"""

def order_card_p6(t, s, o, chev):
    ref, user, amt, st, tone, method, items, ago, open_req = o
    col, soft = tone_colors(t, tone)
    is_qib = (method == "QIB")
    m_icon = SVG_CARD if is_qib else SVG_CASH
    m_col = t["ok"] if is_qib else t["warn"]
    m_soft = t["okSoft"] if is_qib else t["warnSoft"]
    card_bd = f"{t['err']}55" if open_req else t["hairline"]
    req_html = f"""
    <div style="margin-top:7px;padding:5px 9px;border-radius:9px;background:{t['errSoft']};color:{t['err']};font-size:11.5px;font-weight:700;display:flex;align-items:center;gap:5px;">
      <span>●</span><span>{s['openReq']}</span>
    </div>
    """ if open_req else ""
    return f"""
    <div style="background:{t['surface']};border:1px solid {card_bd};border-radius:18px;padding:12px 13px;box-shadow:{t['shadow']};">
      <div style="display:flex;align-items:center;gap:10px;">
        <div style="width:38px;height:38px;border-radius:12px;background:{m_soft};color:{m_col};display:flex;align-items:center;justify-content:center;flex-shrink:0;">{m_icon}</div>
        <div style="flex:1;min-width:0;">
          <div style="display:flex;align-items:baseline;justify-content:space-between;gap:6px;">
            <span style="direction:ltr;unicode-bidi:isolate;font-family:-apple-system,sans-serif;font-size:13.5px;font-weight:800;color:{t['text']};">{ref}</span>
            <div style="display:flex;align-items:center;gap:5px;flex-shrink:0;">
              <span style="direction:ltr;unicode-bidi:isolate;font-family:-apple-system,sans-serif;font-variant-numeric:tabular-nums;font-size:15px;font-weight:800;color:{t['text']};">{amt}</span>
              <span style="color:{t['textSec']};opacity:0.8;">{chev}</span>
            </div>
          </div>
          <div style="display:flex;align-items:center;justify-content:space-between;gap:6px;margin-top:2px;">
            <span style="font-size:12.5px;color:{t['textSec']};white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">{user} · {ago}</span>
            <span style="font-size:11.5px;font-weight:700;color:{col};background:{soft};padding:2px 8px;border-radius:999px;flex-shrink:0;">{st}</span>
          </div>
        </div>
      </div>
      <div style="margin-top:8px;padding-top:8px;border-top:1px solid {t['hairSoft']};display:flex;align-items:center;justify-content:space-between;gap:8px;">
        <span style="font-size:12.5px;color:{t['textSec']};white-space:nowrap;overflow:hidden;text-overflow:ellipsis;flex:1;">{items}</span>
        <span style="font-size:11px;font-weight:700;color:{m_col};background:{m_soft};padding:2px 7px;border-radius:7px;flex-shrink:0;">{method}</span>
      </div>
      {req_html}
    </div>
    """

# P1: KPI Tray + Unified Grouped Financial Ledger
def build_p1(t, s, chev):
    rows = ""
    for idx, o in enumerate(s["orders"]):
        ref, user, amt, st, tone, method, items, ago, open_req = o
        col, soft = tone_colors(t, tone)
        bt = f"border-top:1px solid {t['hairSoft']};" if idx > 0 else ""
        rows += f"""
        <div style="padding:11px 13px;{bt}display:flex;flex-direction:column;gap:4px;">
          <div style="display:flex;align-items:center;justify-content:space-between;">
            <span style="direction:ltr;font-family:-apple-system,sans-serif;font-size:13.5px;font-weight:800;color:{t['text']};">{ref}</span>
            <span style="direction:ltr;font-family:-apple-system,sans-serif;font-size:15px;font-weight:800;color:{t['text']};">{amt}</span>
          </div>
          <div style="display:flex;align-items:center;justify-content:space-between;gap:6px;">
            <span style="font-size:12px;color:{t['textSec']};">{user} · {method} · {ago}</span>
            <span style="font-size:11px;font-weight:700;color:{col};background:{soft};padding:2px 8px;border-radius:999px;">{st}</span>
          </div>
          <div style="font-size:12px;color:{t['textSec']};white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">{items}</div>
        </div>
        """
    return f"""
    <div style="display:flex;flex-direction:column;gap:10px;">
      {kpi_tray(t, s)}
      {search_date_row(t, s)}
      {chip_rail(t, s)}
      <div style="margin:0 18px;background:{t['surface']};border:1px solid {t['hairline']};border-radius:18px;overflow:hidden;box-shadow:{t['shadow']};">{rows}</div>
    </div>
    """

# P2: Slim Metric Pills + Leading Status-Bar Cards
def build_p2(t, s, chev):
    cards = ""
    for o in s["orders"]:
        ref, user, amt, st, tone, method, items, ago, open_req = o
        col, soft = tone_colors(t, tone)
        cards += f"""
        <div style="background:{t['surface']};border:1px solid {t['hairline']};border-radius:16px;padding:11px 13px;display:flex;gap:10px;box-shadow:{t['shadow']};">
          <div style="width:4px;border-radius:2px;background:{col};flex-shrink:0;"></div>
          <div style="flex:1;min-width:0;display:flex;flex-direction:column;gap:4px;">
            <div style="display:flex;align-items:center;justify-content:space-between;">
              <span style="direction:ltr;font-family:-apple-system,sans-serif;font-size:13.5px;font-weight:800;">{ref}</span>
              <span style="direction:ltr;font-family:-apple-system,sans-serif;font-size:15px;font-weight:800;">{amt}</span>
            </div>
            <div style="display:flex;align-items:center;justify-content:space-between;">
              <span style="font-size:12px;color:{t['textSec']};">{user} · {method}</span>
              <span style="font-size:11px;font-weight:700;color:{col};background:{soft};padding:2px 8px;border-radius:999px;">{st}</span>
            </div>
            <div style="display:flex;align-items:center;justify-content:space-between;font-size:12px;color:{t['textSec']};">
              <span style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">{items}</span>
              <span style="flex-shrink:0;">{ago}</span>
            </div>
          </div>
        </div>
        """
    return f"""
    <div style="display:flex;flex-direction:column;gap:9px;">
      <div style="display:flex;gap:7px;padding:0 18px;">
        <span style="padding:7px 11px;border-radius:12px;background:{t['primary']};color:#fff;font-size:12.5px;font-weight:700;">{s['loaded']} 20</span>
        <span style="padding:7px 11px;border-radius:12px;background:{t['warnSoft']};color:{t['warn']};font-size:12.5px;font-weight:700;">{s['pending']} 5</span>
        <span style="padding:7px 11px;border-radius:12px;background:{t['infoSoft']};color:{t['info']};font-size:12.5px;font-weight:700;">{s['processing']} 1</span>
      </div>
      {search_date_row(t, s)}
      <div style="display:flex;flex-direction:column;gap:8px;padding:0 18px;">{cards}</div>
    </div>
    """

# P3: Sticky Search+Chips + Receipt-Slip Cards
def build_p3(t, s, chev):
    cards = ""
    for o in s["orders"][:3]:
        ref, user, amt, st, tone, method, items, ago, open_req = o
        col, soft = tone_colors(t, tone)
        cards += f"""
        <div style="background:{t['surface']};border:1px solid {t['hairline']};border-radius:18px;overflow:hidden;box-shadow:{t['shadow']};">
          <div style="padding:11px 13px;display:flex;align-items:center;justify-content:space-between;">
            <div>
              <div style="direction:ltr;font-family:-apple-system,sans-serif;font-size:13.5px;font-weight:800;">{ref}</div>
              <div style="font-size:12px;color:{t['textSec']};">{user}</div>
            </div>
            <div style="text-align:end;">
              <div style="direction:ltr;font-family:-apple-system,sans-serif;font-size:15.5px;font-weight:800;">{amt}</div>
              <span style="font-size:11px;font-weight:700;color:{col};">{st}</span>
            </div>
          </div>
          <div style="background:{t['porcelain']};padding:7px 13px;display:flex;align-items:center;justify-content:space-between;font-size:12px;color:{t['textSec']};">
            <span style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">{items}</span>
            <span style="flex-shrink:0;">{method} · {ago}</span>
          </div>
        </div>
        """
    return f"""
    <div style="display:flex;flex-direction:column;gap:9px;">
      <div style="background:{t['surface']};border-bottom:1px solid {t['hairline']};padding:8px 0 10px;display:flex;flex-direction:column;gap:8px;">
        {search_date_row(t, s)}
        {chip_rail(t, s)}
      </div>
      {kpi_tray(t, s)}
      <div style="display:flex;flex-direction:column;gap:9px;padding:0 18px;">{cards}</div>
    </div>
    """

# P4: Segmented Priority Tabs + Compact Table
def build_p4(t, s, chev):
    tabs = [s["chips"][0], s["chips"][1], s["chips"][3], "More ▾"]
    tab_html = "".join(
        f'<div style="flex:1;text-align:center;padding:7px 4px;border-radius:10px;font-size:12.5px;font-weight:700;{"background:"+t["surface"]+";color:"+t["text"]+";box-shadow:0 2px 6px rgba(0,0,0,0.06);" if i==0 else "color:"+t["textSec"]+";"}">{lb}</div>'
        for i, lb in enumerate(tabs)
    )
    return f"""
    <div style="display:flex;flex-direction:column;gap:10px;">
      {search_date_row(t, s)}
      <div style="margin:0 18px;padding:3px;border-radius:13px;background:{t['porcelain']};display:flex;gap:3px;">{tab_html}</div>
      <div style="display:flex;flex-direction:column;gap:9px;padding:0 18px;">
        {''.join(order_card_p6(t, s, o, chev) for o in s['orders'][:4])}
      </div>
    </div>
    """

# P5: Stripped HIG Native Control
def build_p5(t, s, chev):
    rows = ""
    for idx, o in enumerate(s["orders"]):
        ref, user, amt, st, tone, method, items, ago, open_req = o
        bt = f"border-top:1px solid {t['hairSoft']};" if idx > 0 else ""
        rows += f"""
        <div style="padding:12px 14px;{bt}display:flex;justify-content:space-between;align-items:center;">
          <div>
            <div style="direction:ltr;font-family:-apple-system,sans-serif;font-size:14px;font-weight:700;">{ref}</div>
            <div style="font-size:12px;color:{t['textSec']};margin-top:2px;">{user} · {st} · {ago}</div>
          </div>
          <div style="direction:ltr;font-family:-apple-system,sans-serif;font-size:15px;font-weight:700;">{amt}</div>
        </div>
        """
    return f"""
    <div style="display:flex;flex-direction:column;gap:10px;">
      {search_date_row(t, s)}
      {chip_rail(t, s)}
      <div style="margin:0 18px;background:{t['surface']};border:1px solid {t['hairline']};border-radius:16px;overflow:hidden;">{rows}</div>
    </div>
    """

# P6: Settlement Command Cockpit (Synthesis Winner)
def build_p6(t, s, chev, tablet=False):
    cards = "".join(order_card_p6(t, s, o, chev) for o in s["orders"])
    list_html = (
        f'<div style="display:grid;grid-template-columns:1fr 1fr;gap:10px;padding:0 18px;">{cards}</div>'
        if tablet else
        f'<div style="display:flex;flex-direction:column;gap:9px;padding:0 18px;">{cards}</div>'
    )
    return f"""
    <div style="display:flex;flex-direction:column;gap:10px;">
      {kpi_tray(t, s, active="all")}
      {search_date_row(t, s)}
      {chip_rail(t, s, active_idx=0)}
      {list_html}
    </div>
    """

def wrap(body, t, s, tag, w=393, h=852):
    return f"""<!DOCTYPE html>
<html dir="ltr"><head><meta charset="utf-8"/><style>
{FONT_CSS}
*{{box-sizing:border-box;margin:0;padding:0;}}
html,body{{width:{max(w+60,520)}px;height:{h+40}px;background:{t['bg']};font-family:'Beiruti',-apple-system,sans-serif;-webkit-font-smoothing:antialiased;color:{t['text']};}}
.screen{{position:fixed;top:0;left:0;width:{w}px;height:{h}px;direction:{s['dir']};background:{t['bg']};display:flex;flex-direction:column;overflow:hidden;}}
</style></head><body>
<div class="screen">
  {status_bar(t, w)}
  {nav_bar(t, s, tag)}
  <div style="flex:1;overflow:hidden;">{body}</div>
</div>
</body></html>"""

JOBS = [
    ("P1-triage-ledger-en-light", lambda: wrap(build_p1(THEMES["light"], STRINGS["en"], SVG_CHEV_LTR), THEMES["light"], STRINGS["en"], "P1 · R1"), 393, 852),
    ("P2-slim-bar-en-light", lambda: wrap(build_p2(THEMES["light"], STRINGS["en"], SVG_CHEV_LTR), THEMES["light"], STRINGS["en"], "P2 · R1"), 393, 852),
    ("P3-sticky-lens-en-light", lambda: wrap(build_p3(THEMES["light"], STRINGS["en"], SVG_CHEV_LTR), THEMES["light"], STRINGS["en"], "P3 · R2"), 393, 852),
    ("P4-segmented-en-light", lambda: wrap(build_p4(THEMES["light"], STRINGS["en"], SVG_CHEV_LTR), THEMES["light"], STRINGS["en"], "P4 · R2"), 393, 852),
    ("P5-hig-control-en-light", lambda: wrap(build_p5(THEMES["light"], STRINGS["en"], SVG_CHEV_LTR), THEMES["light"], STRINGS["en"], "P5 · R3 Control"), 393, 852),
    ("P6-cockpit-en-light", lambda: wrap(build_p6(THEMES["light"], STRINGS["en"], SVG_CHEV_LTR), THEMES["light"], STRINGS["en"], "P6 · R3"), 393, 852),
    ("P6-cockpit-ar-light", lambda: wrap(build_p6(THEMES["light"], STRINGS["ar"], SVG_CHEV_RTL), THEMES["light"], STRINGS["ar"], "P6 · AR Light"), 393, 852),
    ("P6-cockpit-ar-dark", lambda: wrap(build_p6(THEMES["dark"], STRINGS["ar"], SVG_CHEV_RTL), THEMES["dark"], STRINGS["ar"], "P6 · AR Dark"), 393, 852),
    ("P6-cockpit-en-dark", lambda: wrap(build_p6(THEMES["dark"], STRINGS["en"], SVG_CHEV_LTR), THEMES["dark"], STRINGS["en"], "P6 · EN Dark"), 393, 852),
    ("P6-cockpit-ipad-ar", lambda: wrap(build_p6(THEMES["light"], STRINGS["ar"], SVG_CHEV_RTL, tablet=True), THEMES["light"], STRINGS["ar"], "P6 · iPad 2-Col", 820, 660), 820, 660),
]

for name, fn, w, h in JOBS:
    hp = ART / f"{name}.html"
    rp = ART / f"{name}.raw.png"
    pp = ART / f"{name}.png"
    hp.write_text(fn(), encoding="utf-8")
    subprocess.run([
        CHROME, "--headless=new", "--no-sandbox", "--disable-gpu", "--disable-dev-shm-usage",
        "--no-first-run", "--no-default-browser-check", "--user-data-dir=/tmp/chrome-axo-pay",
        "--hide-scrollbars", f"--window-size={max(w+60,520)},{h+40}", "--force-device-scale-factor=2",
        f"--screenshot={rp}", f"file://{hp}"
    ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    with Image.open(rp) as im:
        im.crop((0, 0, w*2, h*2)).save(pp)
    rp.unlink(missing_ok=True)
    print(f"Rendered {pp.name} ({w*2}x{h*2})")
