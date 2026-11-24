"""
Vertex SACCO App Documentation Generator
Creates PNG diagram files and an HTML-based PDF documentation
"""

import os
import html
import json

OUT_DIR = r"c:\Users\lenovo\OneDrive\Vertex Registeration\App Documentation"

# ─────────────────────────────────────────────────────────────────────────────
# SHARED STYLES
# ─────────────────────────────────────────────────────────────────────────────
BRAND = {
    "pri":      "#154F4B",
    "pri_dark": "#0A2624",
    "acc":      "#00C864",
    "mint":     "#53FE7A",
    "ink":      "#0C2826",
    "ink_sub":  "#52716E",
    "white":    "#FFFFFF",
    "bg":       "#E8EEEC",
}

COMMON_CSS = """
  @import url('https://fonts.googleapis.com/css2?family=Plus+Jakarta+Sans:wght@400;600;700;800&family=Space+Grotesk:wght@400;600;700;800&display=swap');
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body { font-family: 'Plus Jakarta Sans', sans-serif; background: #E8EEEC; color: #0C2826; }
  h1, h2, h3 { font-family: 'Space Grotesk', sans-serif; }
  .badge  { display:inline-flex;align-items:center;gap:4px;padding:3px 10px;border-radius:9999px;font-size:11px;font-weight:700; }
  .badge-green { background:rgba(0,200,100,.14);color:#007D3E;border:0.5px solid rgba(0,200,100,.3); }
  .badge-teal  { background:rgba(21,79,75,.10);color:#154F4B;border:0.5px solid rgba(21,79,75,.25); }
  .badge-mint  { background:rgba(83,254,122,.18);color:#0A2624;border:0.5px solid rgba(83,254,122,.4); }
  .card { background:#fff;border-radius:20px;padding:20px;box-shadow:0 4px 24px rgba(10,38,36,.08);margin-bottom:16px; }
  .pill-btn { display:inline-flex;align-items:center;gap:6px;padding:10px 20px;border-radius:9999px;font-weight:700;font-size:13px;cursor:pointer;border:none; }
  .pill-btn-primary { background:linear-gradient(135deg,#1C645F,#154F4B);color:#fff;box-shadow:0 4px 14px rgba(21,79,75,.3); }
  .pill-btn-white  { background:#fff;color:#154F4B;box-shadow:0 6px 18px rgba(0,0,0,.18); }
  .step-num { width:28px;height:28px;border-radius:50%;background:#154F4B;color:#fff;font-weight:800;font-size:13px;display:inline-flex;align-items:center;justify-content:center;flex-shrink:0; }
  .flow-arrow { font-size:22px;color:#154F4B;text-align:center;padding:4px 0; }
"""

# ─────────────────────────────────────────────────────────────────────────────
# HELPER: write an HTML file
# ─────────────────────────────────────────────────────────────────────────────
def write_html(name, title, body_html, width=1200):
    path = os.path.join(OUT_DIR, name)
    content = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>{title}</title>
<style>
{COMMON_CSS}
body {{ width:{width}px; padding:0; margin:0; }}
</style>
</head>
<body>
{body_html}
</body>
</html>"""
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)
    print(f"  ✓ {name}")
    return path


# ─────────────────────────────────────────────────────────────────────────────
# 1. MASTER PDF DOCUMENT  (single long HTML → PDF via browser print)
# ─────────────────────────────────────────────────────────────────────────────
def build_master_pdf():
    body = """
<style>
  body { width:794px; padding:0; background:#fff; }
  @page { size: A4; margin:0; }

  /* ---- COVER PAGE ---- */
  .cover { width:794px; height:1123px; background:linear-gradient(160deg,#071E1D 0%,#0A2624 40%,#0C3433 70%,#0E3C38 100%);
           display:flex;flex-direction:column;align-items:center;justify-content:center;position:relative;overflow:hidden; }
  .cover::before { content:'';position:absolute;top:-80px;right:-60px;width:400px;height:400px;border-radius:50%;
                   background:radial-gradient(circle,rgba(0,200,100,.22),transparent 70%);filter:blur(50px); }
  .cover::after  { content:'';position:absolute;bottom:0;left:0;right:0;height:400px;
                   background:radial-gradient(ellipse 130% 90% at 50% 100%,rgba(0,200,100,.4),transparent 80%); }
  .cover-inner { position:relative;z-index:2;text-align:center;padding:40px; }
  .cover-logo-ring { width:120px;height:120px;border-radius:50%;background:linear-gradient(135deg,#154F4B,#0A2624);
                     border:2px solid rgba(83,254,122,.5);display:flex;align-items:center;justify-content:center;
                     margin:0 auto 28px;box-shadow:0 0 40px rgba(83,254,122,.3); }
  .cover-logo-ring svg { filter:drop-shadow(0 0 10px #53FE7A); }
  .cover-brand { font-family:'Space Grotesk',sans-serif;font-size:40px;font-weight:800;color:#fff;letter-spacing:-.03em;line-height:1; }
  .cover-brand span { color:#53FE7A; }
  .cover-sub { font-size:16px;color:rgba(255,255,255,.75);margin-top:10px;font-weight:500; }
  .cover-title-card { margin-top:28px;background:rgba(255,255,255,.08);border:1px solid rgba(255,255,255,.18);
                      border-radius:16px;padding:18px 32px;backdrop-filter:blur(20px); }
  .cover-title-card h1 { font-family:'Space Grotesk';font-size:22px;font-weight:800;color:#fff; }
  .cover-title-card p  { font-size:12px;color:rgba(255,255,255,.65);margin-top:6px; }
  .cover-meta-row { display:flex;gap:16px;margin-top:28px;justify-content:center; }
  .cover-meta-chip { background:rgba(255,255,255,.1);border:0.5px solid rgba(255,255,255,.25);border-radius:9999px;
                     padding:6px 14px;font-size:11px;font-weight:700;color:rgba(255,255,255,.9); }
  .cover-meta-chip .dot { display:inline-block;width:7px;height:7px;border-radius:50%;background:#53FE7A;margin-right:5px; }

  /* ---- SECTION HEADER ---- */
  .section-header { display:flex;align-items:center;gap:14px;padding:20px 32px 14px;border-bottom:2px solid rgba(21,79,75,.12);margin-bottom:4px; }
  .section-num { width:36px;height:36px;border-radius:50%;background:#154F4B;color:#fff;font-weight:800;font-size:16px;display:flex;align-items:center;justify-content:center;flex-shrink:0; }
  .section-title { font-family:'Space Grotesk';font-size:20px;font-weight:800;color:#0A2624; }
  .section-sub { font-size:11px;color:#52716E;font-weight:600; }

  /* ---- PAGE WRAPPER ---- */
  .pdf-page { width:794px;min-height:1123px;padding:40px 40px 60px;page-break-after:always;position:relative; }
  .pdf-page:last-child { page-break-after:auto; }

  /* ---- STEP FLOW ---- */
  .flow-step { display:flex;gap:14px;align-items:flex-start;padding:14px 0;border-bottom:1px solid rgba(21,79,75,.08); }
  .flow-step:last-child { border-bottom:none; }
  .flow-step-num { width:34px;height:34px;border-radius:50%;background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;
                   font-weight:800;font-size:14px;display:flex;align-items:center;justify-content:center;flex-shrink:0;
                   box-shadow:0 4px 12px rgba(21,79,75,.25); }
  .flow-step-body { flex:1; }
  .flow-step-title { font-weight:800;font-size:14px;color:#0A2624;margin-bottom:3px; }
  .flow-step-desc  { font-size:12px;color:#52716E;line-height:1.5; }
  .flow-step-tags  { display:flex;flex-wrap:wrap;gap:6px;margin-top:8px; }
  .tag { padding:3px 9px;border-radius:9999px;font-size:10px;font-weight:700; }
  .tag-green { background:rgba(0,200,100,.12);color:#007D3E;border:0.5px solid rgba(0,200,100,.25); }
  .tag-teal  { background:rgba(21,79,75,.08);color:#154F4B;border:0.5px solid rgba(21,79,75,.2); }
  .tag-mint  { background:rgba(83,254,122,.15);color:#0A2624;border:0.5px solid rgba(83,254,122,.35); }
  .tag-orange{ background:rgba(234,88,12,.1);color:#c2410c;border:0.5px solid rgba(234,88,12,.2); }

  /* ---- FEATURE GRID ---- */
  .feat-grid { display:grid;grid-template-columns:1fr 1fr;gap:16px;margin-top:16px; }
  .feat-card { background:#fff;border:0.5px solid rgba(21,79,75,.14);border-radius:16px;padding:16px;box-shadow:0 2px 10px rgba(10,38,36,.04); }
  .feat-card-icon { width:40px;height:40px;border-radius:12px;background:linear-gradient(135deg,#154F4B,#0A2624);
                    display:flex;align-items:center;justify-content:center;margin-bottom:10px; }
  .feat-card-title { font-weight:800;font-size:13.5px;color:#0A2624;margin-bottom:4px; }
  .feat-card-sub   { font-size:11px;color:#52716E;line-height:1.5; }
  .feat-card-badge { font-size:10px;font-weight:700;color:#007D3E;background:rgba(0,200,100,.1);padding:2px 8px;border-radius:9999px;margin-top:8px;display:inline-block; }

  /* ---- MODAL CARDS ---- */
  .modal-card { background:linear-gradient(180deg,#fff,#F8FAF9);border:0.5px solid rgba(21,79,75,.12);border-radius:16px;padding:16px;margin-bottom:12px;display:flex;gap:14px; }
  .modal-card-icon { width:38px;height:38px;border-radius:12px;background:rgba(21,79,75,.08);color:#154F4B;display:flex;align-items:center;justify-content:center;flex-shrink:0;font-size:18px; }
  .modal-card-title { font-weight:800;font-size:13px;color:#0A2624; }
  .modal-card-desc  { font-size:11px;color:#52716E;line-height:1.5;margin-top:3px; }

  /* ---- TWO-COL SPEC TABLE ---- */
  .spec-table { width:100%;border-collapse:collapse;margin-top:12px; }
  .spec-table th { background:rgba(21,79,75,.06);font-size:11px;font-weight:800;color:#154F4B;text-transform:uppercase;letter-spacing:.04em;padding:8px 12px;text-align:left;border-bottom:1px solid rgba(21,79,75,.12); }
  .spec-table td { padding:8px 12px;font-size:12px;border-bottom:0.5px solid rgba(21,79,75,.06);vertical-align:top; }
  .spec-table td:first-child { font-weight:700;color:#0A2624; }
  .spec-table td:last-child  { color:#52716E; }

  /* ---- INLINE PHONE MOCKUP ---- */
  .phone-mock { width:180px;min-height:300px;border:8px solid #16181B;border-radius:36px;background:#071E1D;overflow:hidden;position:relative;box-shadow:0 20px 50px rgba(0,0,0,.35);flex-shrink:0; }
  .phone-mock-screen { background:linear-gradient(180deg,#071E1D,#0A2624,#0C3433);height:100%;padding:12px;display:flex;flex-direction:column; }
  .phone-status { display:flex;justify-content:space-between;align-items:center;color:rgba(255,255,255,.7);font-size:9px;font-weight:600;margin-bottom:8px; }
  .phone-island { width:60px;height:14px;background:#000;border-radius:9999px;margin:0 auto 8px; }

  /* ---- FOOTER ---- */
  .pdf-footer { position:absolute;bottom:20px;left:40px;right:40px;display:flex;justify-content:space-between;align-items:center;border-top:1px solid rgba(21,79,75,.1);padding-top:10px; }
  .pdf-footer-brand { font-family:'Space Grotesk';font-size:11px;font-weight:800;color:#154F4B; }
  .pdf-footer-page  { font-size:10px;color:#52716E; }

  /* ---- HIGHLIGHT BOX ---- */
  .highlight-box { background:linear-gradient(135deg,rgba(21,79,75,.06),rgba(0,200,100,.06));border:1px solid rgba(21,79,75,.14);border-radius:14px;padding:14px 16px;margin:12px 0; }
  .highlight-box-title { font-weight:800;font-size:12px;color:#154F4B;margin-bottom:6px; }
  .highlight-box p { font-size:11.5px;color:#0C2826;line-height:1.6; }

  /* ---- PROCESS ARROW ---- */
  .process-arrow { text-align:center;font-size:20px;color:rgba(21,79,75,.5);padding:2px 0; }
  .process-box { background:#fff;border:0.5px solid rgba(21,79,75,.14);border-radius:14px;padding:12px 16px;text-align:center;position:relative; }
  .process-box-num { position:absolute;top:-10px;left:50%;transform:translateX(-50%);width:22px;height:22px;border-radius:50%;background:#154F4B;color:#fff;font-size:10px;font-weight:800;display:flex;align-items:center;justify-content:center; }
  .process-box-title { font-weight:800;font-size:12px;color:#0A2624;margin-top:4px; }
  .process-box-sub   { font-size:10px;color:#52716E;margin-top:3px; }
  .process-row { display:flex;align-items:center;gap:6px;margin-bottom:8px; }
  .process-row .process-box { flex:1; }

  /* ─── INDEX PAGE ─── */
  .toc-entry { display:flex;align-items:center;gap:14px;padding:10px 0;border-bottom:0.5px dashed rgba(21,79,75,.12); }
  .toc-entry:last-child { border-bottom:none; }
  .toc-entry-num { font-family:'Space Grotesk';font-size:18px;font-weight:800;color:rgba(21,79,75,.25);width:30px;flex-shrink:0; }
  .toc-entry-title { flex:1;font-weight:700;font-size:13px;color:#0A2624; }
  .toc-entry-desc  { font-size:11px;color:#52716E; }
  .toc-entry-page  { font-size:11px;font-weight:700;color:#154F4B;white-space:nowrap; }
</style>

<!-- ═══════════════════════════════════════════════
     COVER PAGE
     ═══════════════════════════════════════════════ -->
<div class="pdf-page" style="padding:0;">
  <div class="cover">
    <div class="cover-inner">
      <div class="cover-logo-ring">
        <svg width="60" height="60" viewBox="0 0 100 100">
          <circle cx="50" cy="50" r="40" fill="none" stroke="#53FE7A" stroke-width="4"/>
          <text x="50" y="58" text-anchor="middle" fill="#53FE7A" font-size="28" font-weight="bold" font-family="Space Grotesk">V</text>
        </svg>
      </div>
      <div class="cover-brand">VERTEX <span>SACCO</span></div>
      <div class="cover-sub">Smart Cooperative Mobile Banking Platform</div>
      <div class="cover-title-card">
        <h1>Application Process Documentation</h1>
        <p>Complete User &amp; Developer Guide — All Screens, Features &amp; Workflows</p>
      </div>
      <div class="cover-meta-row">
        <div class="cover-meta-chip"><span class="dot"></span>Version 2026.11</div>
        <div class="cover-meta-chip"><span class="dot"></span>11,620 Lines · Single-File PWA</div>
        <div class="cover-meta-chip"><span class="dot"></span>Addis Ababa, Ethiopia</div>
      </div>
    </div>
  </div>
</div>

<!-- ═══════════════════════════════════════════════
     TABLE OF CONTENTS
     ═══════════════════════════════════════════════ -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">📋</div>
    <div>
      <div class="section-title">Table of Contents</div>
      <div class="section-sub">Complete guide to all pages in this document</div>
    </div>
  </div>
  <div style="margin-top:24px;">
    <div class="toc-entry">
      <div class="toc-entry-num">01</div>
      <div>
        <div class="toc-entry-title">App Overview &amp; Architecture</div>
        <div class="toc-entry-desc">Technology stack, brand system, and high-level structure</div>
      </div>
      <div class="toc-entry-page">Page 3</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">02</div>
      <div>
        <div class="toc-entry-title">Screen 1 — Hero Landing Screen</div>
        <div class="toc-entry-desc">Intro view, 3D animated coin, feature chips, action buttons</div>
      </div>
      <div class="toc-entry-page">Page 4</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">03</div>
      <div>
        <div class="toc-entry-title">Registration Flow (Steps 1–7)</div>
        <div class="toc-entry-desc">Channel → Verification → Password → Personal → Address → Shares → Authorize</div>
      </div>
      <div class="toc-entry-page">Page 5–8</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">04</div>
      <div>
        <div class="toc-entry-title">Digital Passbook &amp; Member Login</div>
        <div class="toc-entry-desc">CBS passbook, member number, returning user biometric login</div>
      </div>
      <div class="toc-entry-page">Page 9</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">05</div>
      <div>
        <div class="toc-entry-title">Dashboard — Home Tab</div>
        <div class="toc-entry-desc">Hero balance card, ad carousel, 6 core service tiles, credit widget, activity feed</div>
      </div>
      <div class="toc-entry-page">Page 10</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">06</div>
      <div>
        <div class="toc-entry-title">Dashboard — Accounts Tab</div>
        <div class="toc-entry-desc">Savings account, share capital card, emergency fund</div>
      </div>
      <div class="toc-entry-page">Page 11</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">07</div>
      <div>
        <div class="toc-entry-title">Dashboard — Loans &amp; Credit Tab</div>
        <div class="toc-entry-desc">Borrowing limit, loan catalog (8 types), active loan status</div>
      </div>
      <div class="toc-entry-page">Page 12</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">08</div>
      <div>
        <div class="toc-entry-title">Dashboard — Profile &amp; Settings Tab</div>
        <div class="toc-entry-desc">Profile, Ranking/Prestige, Settings, About &amp; Branches</div>
      </div>
      <div class="toc-entry-page">Page 13</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">09</div>
      <div>
        <div class="toc-entry-title">Service Modals — All 8 Bottom-Sheet Drawers</div>
        <div class="toc-entry-desc">Deposit, Instant Credit, Loan Catalog, Win &amp; Earn, Savings Plans, Passbook, Guarantor, Dividend, Branch Desk, Receipt, Notifications, AI Assistant</div>
      </div>
      <div class="toc-entry-page">Page 14–17</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">10</div>
      <div>
        <div class="toc-entry-title">Vertex Intelligence — AI Chat Assistant</div>
        <div class="toc-entry-desc">AI bot, quick-prompt chips, chat thread, smart responses</div>
      </div>
      <div class="toc-entry-page">Page 18</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">11</div>
      <div>
        <div class="toc-entry-title">Notifications &amp; Announcements System</div>
        <div class="toc-entry-desc">Notification drawer, detail popout, 3 notification types</div>
      </div>
      <div class="toc-entry-page">Page 19</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">12</div>
      <div>
        <div class="toc-entry-title">App State Machine &amp; Data Flow</div>
        <div class="toc-entry-desc">localStorage persistence, appState object, lifecycle hooks</div>
      </div>
      <div class="toc-entry-page">Page 20</div>
    </div>
    <div class="toc-entry">
      <div class="toc-entry-num">13</div>
      <div>
        <div class="toc-entry-title">Feature Specification Reference</div>
        <div class="toc-entry-desc">Complete table of all features, rates, and technical details</div>
      </div>
      <div class="toc-entry-page">Page 21</div>
    </div>
  </div>
  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 2 of 22</div>
  </div>
</div>

<!-- ═══════════════════════════════════════════════
     PAGE 3: APP OVERVIEW & ARCHITECTURE
     ═══════════════════════════════════════════════ -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">01</div>
    <div>
      <div class="section-title">App Overview &amp; Architecture</div>
      <div class="section-sub">Technology stack, brand system &amp; structural summary</div>
    </div>
  </div>

  <div style="display:flex;gap:20px;margin-top:16px;">
    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">📱 What is Vertex SACCO App?</div>
        <p style="font-size:12px;color:#52716E;line-height:1.65;">
          Vertex SACCO is a <strong>single-file Progressive Web App (PWA)</strong> for a cooperative savings and credit organization (SACCO) based in Addis Ababa, Ethiopia. The entire application — 11,620 lines of HTML, CSS, and JavaScript — ships as one <code>customer-registration.html</code> file, requiring zero backend at runtime for the demo experience.
        </p>
        <div style="display:flex;flex-wrap:wrap;gap:6px;margin-top:12px;">
          <span class="tag tag-teal">Single-file PWA</span>
          <span class="tag tag-green">No dependencies / CDN only</span>
          <span class="tag tag-teal">localStorage state</span>
          <span class="tag tag-green">Mobile-first responsive</span>
          <span class="tag tag-mint">iPhone 16 Pro mockup UI</span>
        </div>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">🎨 Brand System</div>
        <table class="spec-table">
          <tr><th>Token</th><th>Value</th><th>Usage</th></tr>
          <tr><td>--pri</td><td style="font-family:monospace;color:#154F4B;">#154F4B</td><td>Primary Deep Teal — buttons, icons</td></tr>
          <tr><td>--pri-dark</td><td style="font-family:monospace;color:#0A2624;">#0A2624</td><td>Dark Navy — gradients, overlays</td></tr>
          <tr><td>--acc</td><td style="font-family:monospace;color:#00C864;">#00C864</td><td>Emerald Pulse — success, accents</td></tr>
          <tr><td>--mint</td><td style="font-family:monospace;color:#22c55e;">#53FE7A</td><td>Electric Mint — AI, highlights</td></tr>
          <tr><td>--ink</td><td style="font-family:monospace;">#0C2826</td><td>Primary text</td></tr>
          <tr><td>--ink-sub</td><td style="font-family:monospace;">#52716E</td><td>Secondary / caption text</td></tr>
        </table>
      </div>
    </div>

    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:12px;">🏗️ App Structure Layers</div>
        <div style="display:flex;flex-direction:column;gap:8px;">
          <div style="background:linear-gradient(135deg,#071E1D,#0A2624);border-radius:12px;padding:12px;color:#fff;">
            <div style="font-size:11px;font-weight:700;color:rgba(255,255,255,.65);text-transform:uppercase;letter-spacing:.06em;">Layer 1 — Ambient Background</div>
            <div style="font-size:12px;margin-top:4px;">Deep teal gradient canvas · atmospheric glow aura · dune wave shape</div>
          </div>
          <div style="background:#154F4B;border-radius:12px;padding:12px;color:#fff;">
            <div style="font-size:11px;font-weight:700;color:rgba(255,255,255,.65);text-transform:uppercase;letter-spacing:.06em;">Layer 2 — Phone Mockup Device</div>
            <div style="font-size:12px;margin-top:4px;">iPhone 16 Pro bezel · status bar · Dynamic Island notch</div>
          </div>
          <div style="background:#fff;border:1px solid rgba(21,79,75,.15);border-radius:12px;padding:12px;">
            <div style="font-size:11px;font-weight:700;color:#154F4B;text-transform:uppercase;letter-spacing:.06em;">Layer 3 — Hero Screen (Intro)</div>
            <div style="font-size:12px;margin-top:4px;color:#52716E;">3D spinning coin · brand chips · action buttons</div>
          </div>
          <div style="background:#EBF4F2;border-radius:12px;padding:12px;">
            <div style="font-size:11px;font-weight:700;color:#154F4B;text-transform:uppercase;letter-spacing:.06em;">Layer 4 — Step Sheet Card (Registration)</div>
            <div style="font-size:12px;margin-top:4px;color:#52716E;">Bottom-sheet modal · 7-step flow · story progress bar</div>
          </div>
          <div style="background:linear-gradient(135deg,#F8FAF9,#fff);border:1px solid rgba(0,200,100,.2);border-radius:12px;padding:12px;">
            <div style="font-size:11px;font-weight:700;color:#007D3E;text-transform:uppercase;letter-spacing:.06em;">Layer 5 — Full-Screen Dashboard</div>
            <div style="font-size:12px;margin-top:4px;color:#52716E;">4 tabs · 8 service modals · AI assistant · notification system</div>
          </div>
        </div>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">📐 Fonts Used</div>
        <table class="spec-table">
          <tr><td>Plus Jakarta Sans</td><td>Primary body, buttons, inputs</td></tr>
          <tr><td>Space Grotesk</td><td>Headings, amounts, member IDs</td></tr>
          <tr><td>Noto Sans Ethiopic</td><td>Amharic / Ethiopic script</td></tr>
        </table>
      </div>
    </div>
  </div>

  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 3 of 22</div>
  </div>
</div>

<!-- ═══════════════════════════════════════════════
     PAGE 4: HERO LANDING SCREEN
     ═══════════════════════════════════════════════ -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">02</div>
    <div>
      <div class="section-title">Screen 1 — Hero Landing Screen</div>
      <div class="section-sub">First screen the user sees · cinematic, immersive intro experience</div>
    </div>
  </div>

  <div class="highlight-box" style="margin-top:16px;">
    <div class="highlight-box-title">🎯 Purpose</div>
    <p>The Hero Landing Screen serves as the app's cinematic welcome gate. It communicates the Vertex SACCO brand identity, showcases three core value propositions, and provides two clear paths: <strong>Start Registration</strong> (new members) and <strong>Member Sign In</strong> (returning members). The 3D animated coin reinforces trust and financial credibility.</p>
  </div>

  <div style="display:flex;gap:20px;margin-top:16px;">
    <div style="flex:2;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:12px;">🖥️ Screen Elements &amp; Behavior</div>

        <div class="flow-step">
          <div class="flow-step-num">A</div>
          <div class="flow-step-body">
            <div class="flow-step-title">Desktop Top Bar</div>
            <div class="flow-step-desc">Shows "Vertex SACCO Live" badge (green dot) on the left and a "Staff Registration Desk →" link on the right, linking to the member-registration portal. Hidden on mobile screens (&lt;440px).</div>
          </div>
        </div>

        <div class="flow-step">
          <div class="flow-step-num">B</div>
          <div class="flow-step-body">
            <div class="flow-step-title">Phone Device Frame (iPhone 16 Pro Mockup)</div>
            <div class="flow-step-desc">Realistic 390×780px iPhone frame with black matte bezel (10px border), status bar showing real-time clock, Dynamic Island notch with camera/speaker dots, and battery/WiFi/signal icons.</div>
            <div class="flow-step-tags"><span class="tag tag-teal">Real-time clock updates every 10s</span><span class="tag tag-green">Responsive: fills 100% on mobile</span></div>
          </div>
        </div>

        <div class="flow-step">
          <div class="flow-step-num">C</div>
          <div class="flow-step-body">
            <div class="flow-step-title">3D Spinning Vertex Coin (Interactive)</div>
            <div class="flow-step-desc">A realistic 3D CSS coin with front face (Vertex logo), back face (teal texture), beveled rim, 5 edge slices for cylinder depth, and ambient emerald glow. Spins continuously (8s cubic-bezier loop). <strong>Click/tap</strong> triggers a manual 720° flip animation (900ms). The coin sits above a floating shadow.</div>
            <div class="flow-step-tags"><span class="tag tag-mint">CSS 3D transform-style: preserve-3d</span><span class="tag tag-teal">coinRealisticSpin @keyframe (8s)</span><span class="tag tag-green">onClick: flipCoin() function</span></div>
          </div>
        </div>

        <div class="flow-step">
          <div class="flow-step-num">D</div>
          <div class="flow-step-body">
            <div class="flow-step-title">Brand Title &amp; Amharic Subtitle</div>
            <div class="flow-step-desc">"VERTEX" in bold white Space Grotesk (34px), followed by the Amharic subtitle in Noto Sans Ethiopic font for bilingual branding appeal.</div>
          </div>
        </div>

        <div class="flow-step">
          <div class="flow-step-num">E</div>
          <div class="flow-step-body">
            <div class="flow-step-title">Feature Trio Glass Chips</div>
            <div class="flow-step-desc">Three frosted-glass cards arranged in a 3-column grid, each showing an emoji icon and label: <strong>🏦 Savings</strong> (8.5% p.a.), <strong>⚡ Credit</strong> (3x Multiplier), <strong>🏆 Dividends</strong> (12% Yield). Hover effect: translateY(−2px) lift.</div>
            <div class="flow-step-tags"><span class="tag tag-green">glassmorphism: backdrop-filter: blur(18px)</span></div>
          </div>
        </div>

        <div class="flow-step">
          <div class="flow-step-num">F</div>
          <div class="flow-step-body">
            <div class="flow-step-title">Action Buttons (Two-Tier CTA)</div>
            <div class="flow-step-desc"><strong>Primary:</strong> "Start Joining Vertex SACCO →" — deep teal liquid-glass pill button (54px height). Triggers <code>openStepSheet('stepChannel')</code> to begin registration. <strong>Secondary:</strong> "Member Sign In" — pure white pill with teal text. Triggers <code>openMemberLoginSheet()</code> for returning members.</div>
            <div class="flow-step-tags"><span class="tag tag-teal">Primary: onclick openStepSheet('stepChannel')</span><span class="tag tag-orange">Secondary: onclick openMemberLoginSheet()</span></div>
          </div>
        </div>
      </div>
    </div>

    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:13px;color:#0A2624;margin-bottom:10px;">🎬 Animation Timeline</div>
        <table class="spec-table">
          <tr><th>Element</th><th>Animation</th></tr>
          <tr><td>Coin spin</td><td>8s cubic-bezier loop</td></tr>
          <tr><td>Coin glow</td><td>5s glowPulse ease-in-out</td></tr>
          <tr><td>Coin shadow</td><td>8s shadowFloat sync</td></tr>
          <tr><td>Hero blur-out</td><td>0.4s scale(0.94) on sheet open</td></tr>
          <tr><td>Story bar</td><td>0.3s fade-in on sheet open</td></tr>
          <tr><td>Sheet slide-up</td><td>0.45s cubic-bezier spring</td></tr>
        </table>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:13px;color:#0A2624;margin-bottom:10px;">🔗 Triggers &amp; Navigation</div>
        <div style="display:flex;flex-direction:column;gap:8px;font-size:12px;">
          <div style="background:#EBF4F2;border-radius:10px;padding:10px;">
            <div style="font-weight:700;color:#154F4B;">New User Flow</div>
            <div style="color:#52716E;margin-top:3px;">Tap "Start Joining" → Channel Selection Sheet opens (bottom slide-up)</div>
          </div>
          <div style="background:#EBF4F2;border-radius:10px;padding:10px;">
            <div style="font-weight:700;color:#154F4B;">Returning Member Flow</div>
            <div style="color:#52716E;margin-top:3px;">Tap "Member Sign In" → Full-screen login sheet with password + biometric</div>
          </div>
          <div style="background:rgba(0,200,100,.08);border-radius:10px;padding:10px;">
            <div style="font-weight:700;color:#007D3E;">Auto-Detect Returning Member</div>
            <div style="color:#52716E;margin-top:3px;"><code>initLifecycle()</code> checks localStorage on page load — if registered, skips hero and jumps straight to login prompt</div>
          </div>
        </div>
      </div>
    </div>
  </div>

  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 4 of 22</div>
  </div>
</div>

<!-- ═══════════════════════════════════════════════
     PAGE 5–6: REGISTRATION FLOW STEPS 1–4
     ═══════════════════════════════════════════════ -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">03</div>
    <div>
      <div class="section-title">Registration Flow — Steps 1 to 4</div>
      <div class="section-sub">7-step onboarding process from channel selection to personal details</div>
    </div>
  </div>

  <div class="highlight-box" style="margin-top:14px;">
    <div class="highlight-box-title">📋 Registration Overview</div>
    <p>The registration flow is a 7-step, single-page modal experience using animated bottom-sheet cards. The Instagram Story-style progress bar at the top tracks the user through every step. Each step slides in with a spring animation (0.45s cubic-bezier). Steps persist progress via <code>appState.member</code> in-memory object, finalized to <code>localStorage</code> at completion.</p>
  </div>

  <div style="display:flex;gap:8px;align-items:center;margin:16px 0;padding:12px;background:#F4F6F5;border-radius:12px;overflow:hidden;">
    <div class="process-box" style="flex:1;">
      <div class="process-box-num">1</div>
      <div class="process-box-title">Channel</div>
      <div class="process-box-sub">Fayda / Phone</div>
    </div>
    <div class="process-arrow">→</div>
    <div class="process-box" style="flex:1;">
      <div class="process-box-num">2</div>
      <div class="process-box-title">Verify</div>
      <div class="process-box-sub">OTP / NID</div>
    </div>
    <div class="process-arrow">→</div>
    <div class="process-box" style="flex:1;">
      <div class="process-box-num">3</div>
      <div class="process-box-title">Password</div>
      <div class="process-box-sub">Set &amp; Confirm</div>
    </div>
    <div class="process-arrow">→</div>
    <div class="process-box" style="flex:1;">
      <div class="process-box-num">4</div>
      <div class="process-box-title">Personal</div>
      <div class="process-box-sub">Name / DOB</div>
    </div>
    <div class="process-arrow">→</div>
    <div class="process-box" style="flex:1;">
      <div class="process-box-num">5</div>
      <div class="process-box-title">Address</div>
      <div class="process-box-sub">City + Nominee</div>
    </div>
    <div class="process-arrow">→</div>
    <div class="process-box" style="flex:1;">
      <div class="process-box-num">6</div>
      <div class="process-box-title">Shares</div>
      <div class="process-box-sub">Capital + Savings</div>
    </div>
    <div class="process-arrow">→</div>
    <div class="process-box" style="flex:1;">
      <div class="process-box-num">7</div>
      <div class="process-box-title">Authorize</div>
      <div class="process-box-sub">Sign &amp; Submit</div>
    </div>
  </div>

  <div style="display:flex;gap:16px;">
    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#154F4B;margin-bottom:10px;display:flex;align-items:center;gap:8px;">
          <div style="width:26px;height:26px;border-radius:50%;background:#154F4B;color:#fff;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:800;">1</div>
          Step 1: Channel Selection (stepChannel)
        </div>
        <div style="font-size:12px;color:#52716E;line-height:1.6;margin-bottom:10px;">
          The first sheet presents two identity verification methods as selection cards. The user taps to pick one — the selection highlights with a teal border and green background tint.
        </div>
        <table class="spec-table">
          <tr><th>Option</th><th>Details</th></tr>
          <tr>
            <td>🪪 Fayda National ID</td>
            <td>Ethiopian digital national ID system. Enter 12-digit Fayda ID → receive OTP. Auto-fills: Full Name, Gender, DOB from Fayda registry. Field is locked/read-only after verification.</td>
          </tr>
          <tr>
            <td>📱 Phone Number OTP</td>
            <td>Enter Ethiopian mobile number (+251 format). Receive 6-digit SMS OTP. No name auto-fill — user enters manually in Step 4.</td>
          </tr>
        </table>
        <div style="margin-top:10px;">
          <div style="font-size:11px;font-weight:700;color:#0A2624;margin-bottom:4px;">Function: <code>selectChannel(type)</code></div>
          <div style="font-size:11px;color:#52716E;">Toggles active class on cards, shows/hides the relevant sub-input box (Fayda ID field vs Phone field). Called by clicking either card.</div>
        </div>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#154F4B;margin-bottom:10px;display:flex;align-items:center;gap:8px;">
          <div style="width:26px;height:26px;border-radius:50%;background:#154F4B;color:#fff;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:800;">3</div>
          Step 3: Password Creation (stepPassword)
        </div>
        <div style="font-size:12px;color:#52716E;line-height:1.6;margin-bottom:10px;">
          User sets their account password. Two inputs: "New Password" and "Confirm Password". Minimum 6 characters enforced. Both fields must match.
        </div>
        <table class="spec-table">
          <tr><th>Field</th><th>Validation</th></tr>
          <tr><td>New Password</td><td>Min 6 characters · shows error if shorter</td></tr>
          <tr><td>Confirm Password</td><td>Must match first field exactly</td></tr>
        </table>
        <div style="margin-top:10px;">
          <div style="font-size:11px;font-weight:700;color:#0A2624;margin-bottom:4px;">Function: <code>savePasswordStep()</code></div>
          <div style="font-size:11px;color:#52716E;">Validates both fields, saves to <code>appState.member.password</code>. If Fayda channel: pre-fills Personal Info step and locks the name field. Opens stepPersonal.</div>
        </div>
      </div>
    </div>

    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#154F4B;margin-bottom:10px;display:flex;align-items:center;gap:8px;">
          <div style="width:26px;height:26px;border-radius:50%;background:#154F4B;color:#fff;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:800;">2</div>
          Step 2: OTP Verification (stepVerify)
        </div>
        <div style="font-size:12px;color:#52716E;line-height:1.6;margin-bottom:10px;">
          6-cell OTP input row (44×52px each, 14px border-radius). Auto-advances focus on each digit. Backspace returns to previous cell. Paste support distributes digits across all 6 cells automatically.
        </div>
        <div style="background:#F4F6F5;border-radius:12px;padding:10px;margin-bottom:10px;">
          <div style="font-size:11px;font-weight:700;color:#154F4B;margin-bottom:6px;">OTP Cell Behavior</div>
          <div style="display:flex;gap:6px;justify-content:center;">
            <div style="width:36px;height:42px;background:#fff;border:1.5px solid rgba(21,79,75,.3);border-radius:10px;display:flex;align-items:center;justify-content:center;font-weight:800;font-size:16px;color:#154F4B;font-family:'Space Grotesk';">•</div>
            <div style="width:36px;height:42px;background:#fff;border:1.5px solid rgba(21,79,75,.3);border-radius:10px;display:flex;align-items:center;justify-content:center;font-weight:800;font-size:16px;color:#154F4B;font-family:'Space Grotesk';">•</div>
            <div style="width:36px;height:42px;background:#fff;border:1.5px solid #0D2E2B;border-radius:10px;display:flex;align-items:center;justify-content:center;font-weight:800;font-size:16px;color:#154F4B;font-family:'Space Grotesk';box-shadow:0 0 0 3px rgba(21,79,75,.16);">_</div>
            <div style="width:36px;height:42px;background:#fff;border:1.5px solid rgba(21,79,75,.18);border-radius:10px;"></div>
            <div style="width:36px;height:42px;background:#fff;border:1.5px solid rgba(21,79,75,.18);border-radius:10px;"></div>
            <div style="width:36px;height:42px;background:#fff;border:1.5px solid rgba(21,79,75,.18);border-radius:10px;"></div>
          </div>
          <div style="font-size:10px;color:#52716E;text-align:center;margin-top:6px;">Active cell: teal border + ring shadow · auto-advance on digit entry</div>
        </div>
        <table class="spec-table">
          <tr><th>Path</th><th>Function</th><th>Outcome</th></tr>
          <tr><td>Fayda OTP</td><td><code>verifyFaydaOtp()</code></td><td>Auto-fills name, gender, DOB → opens stepPassword</td></tr>
          <tr><td>Phone OTP</td><td><code>verifyPhoneOtp()</code></td><td>Saves phone number → opens stepPassword</td></tr>
        </table>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#154F4B;margin-bottom:10px;display:flex;align-items:center;gap:8px;">
          <div style="width:26px;height:26px;border-radius:50%;background:#154F4B;color:#fff;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:800;">4</div>
          Step 4: Personal Information (stepPersonal)
        </div>
        <div style="font-size:12px;color:#52716E;line-height:1.6;margin-bottom:10px;">
          Collects the member's personal details. If Fayda path was used, Name is pre-filled and read-only (shown with teal background). Phone-path users type their own name.
        </div>
        <table class="spec-table">
          <tr><th>Field</th><th>Type</th><th>Fayda Path</th></tr>
          <tr><td>Full Name</td><td>Text input</td><td>Auto-filled, locked (read-only)</td></tr>
          <tr><td>Gender</td><td>Select dropdown</td><td>Pre-set to "Female"</td></tr>
          <tr><td>Date of Birth</td><td>Date picker</td><td>Pre-set to 1994-03-15</td></tr>
          <tr><td>Occupation</td><td>Text input</td><td>Always manual</td></tr>
        </table>
        <div style="margin-top:10px;font-size:11px;">
          <strong>Function:</strong> <code>savePersonalStep()</code> — validates name not empty, saves all 4 fields to <code>appState.member</code>, opens stepAddress.
        </div>
      </div>
    </div>
  </div>

  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 5 of 22</div>
  </div>
</div>

<!-- PAGE 6: STEPS 5-7 -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">03</div>
    <div>
      <div class="section-title">Registration Flow — Steps 5 to 7</div>
      <div class="section-sub">Address &amp; nominee → Share capital → Authorization &amp; passbook</div>
    </div>
  </div>

  <div style="display:flex;gap:16px;margin-top:16px;">
    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#154F4B;margin-bottom:10px;display:flex;align-items:center;gap:8px;">
          <div style="width:26px;height:26px;border-radius:50%;background:#154F4B;color:#fff;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:800;">5</div>
          Step 5: Address &amp; Nominee (stepAddress)
        </div>
        <table class="spec-table">
          <tr><th>Field</th><th>Details</th></tr>
          <tr><td>City Selection</td><td>Grid of 6 chip buttons: Addis Ababa, Dire Dawa, Bahir Dar, Hawassa, Mekelle, Adama. Tap = active (teal background). One active at a time.</td></tr>
          <tr><td>Sub-city / Woreda</td><td>Free-text. Required — shows inline error if empty.</td></tr>
          <tr><td>Nominee Full Name</td><td>Free-text. Required — beneficiary of the account.</td></tr>
          <tr><td>Nominee Relationship</td><td>Select: Spouse, Sibling, Parent, Child, Colleague, Other</td></tr>
          <tr><td>Nominee Phone</td><td>Ethiopian mobile format validation (+251 / 09xxxxxxxx)</td></tr>
        </table>
        <div style="margin-top:10px;font-size:11px;color:#52716E;">
          <strong>Function:</strong> <code>saveAddressStep()</code> — validates sub-city + nominee name + phone. Calls <code>calcCBS()</code> to compute cost breakdown. Opens stepShares.
        </div>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#154F4B;margin-bottom:10px;display:flex;align-items:center;gap:8px;">
          <div style="width:26px;height:26px;border-radius:50%;background:#154F4B;color:#fff;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:800;">7</div>
          Step 7: Authorization &amp; Final Submit (stepAuthorize)
        </div>
        <div style="font-size:12px;color:#52716E;margin-bottom:10px;line-height:1.6;">
          Review screen showing member name and total payable amount. The member types their full name as a digital signature (pre-filled from Step 4). A T&amp;C checkbox may be shown. Submitting generates the member number and transitions to the passbook.
        </div>
        <table class="spec-table">
          <tr><th>Element</th><th>Details</th></tr>
          <tr><td>Review Panel</td><td>Shows: Full Name, Total Payable (ETB)</td></tr>
          <tr><td>Digital Signature</td><td>Text input, pre-filled with full name</td></tr>
          <tr><td>Submit Action</td><td><code>submitFinalRegistration()</code></td></tr>
        </table>
        <div style="background:rgba(0,200,100,.08);border-radius:12px;padding:10px;margin-top:10px;">
          <div style="font-size:11px;font-weight:700;color:#007D3E;margin-bottom:4px;">What submitFinalRegistration() does:</div>
          <div style="font-size:11px;color:#52716E;line-height:1.6;">
            1. Validates signature field<br>
            2. Generates member number: <code>VTX-M-2026-XXXX</code><br>
            3. Sets <code>appState.isRegistered = true</code><br>
            4. Syncs savings/shares to dashboard state<br>
            5. Creates 3 initial transactions (savings + shares + admission fee)<br>
            6. Saves to <code>localStorage</code><br>
            7. Opens stepPassbook (digital passbook screen)
          </div>
        </div>
      </div>
    </div>

    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#154F4B;margin-bottom:10px;display:flex;align-items:center;gap:8px;">
          <div style="width:26px;height:26px;border-radius:50%;background:#154F4B;color:#fff;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:800;">6</div>
          Step 6: Shares &amp; Savings Selection (stepShares)
        </div>
        <div style="font-size:12px;color:#52716E;margin-bottom:10px;line-height:1.6;">
          The financial configuration step. Determines how much the member invests in share capital and commits to monthly savings. Features an interactive stepper for shares and chip grid for savings amounts.
        </div>
        <div style="background:#F4F6F5;border-radius:12px;padding:12px;margin-bottom:10px;">
          <div style="font-size:11px;font-weight:700;color:#154F4B;margin-bottom:8px;">Shares Stepper Widget</div>
          <div style="display:flex;align-items:center;justify-content:space-between;background:#fff;border:1.5px solid rgba(21,79,75,.14);border-radius:14px;padding:8px 14px;">
            <div style="width:32px;height:32px;border-radius:50%;background:rgba(21,79,75,.08);display:flex;align-items:center;justify-content:center;font-size:18px;font-weight:800;color:#154F4B;">−</div>
            <div style="text-align:center;">
              <div style="font-family:'Space Grotesk';font-size:22px;font-weight:800;color:#154F4B;">1</div>
              <div style="font-size:10px;color:#52716E;">shares × ETB 1,000</div>
            </div>
            <div style="width:32px;height:32px;border-radius:50%;background:rgba(21,79,75,.08);display:flex;align-items:center;justify-content:center;font-size:18px;font-weight:800;color:#154F4B;">+</div>
          </div>
          <div style="font-size:10px;color:#52716E;margin-top:4px;text-align:center;">Range: 1 – 50 shares · ETB 1,000 per share · <code>alterShares(±1)</code></div>
        </div>

        <div style="background:#F4F6F5;border-radius:12px;padding:12px;margin-bottom:10px;">
          <div style="font-size:11px;font-weight:700;color:#154F4B;margin-bottom:8px;">Monthly Savings Chip Grid</div>
          <div style="display:grid;grid-template-columns:repeat(3,1fr);gap:6px;">
            <div style="background:#154F4B;color:#fff;border-radius:10px;padding:8px;text-align:center;font-size:11px;font-weight:700;">ETB 500</div>
            <div style="background:#fff;border:1.5px solid rgba(21,79,75,.12);border-radius:10px;padding:8px;text-align:center;font-size:11px;font-weight:700;color:#0A2624;">1,000</div>
            <div style="background:#fff;border:1.5px solid rgba(21,79,75,.12);border-radius:10px;padding:8px;text-align:center;font-size:11px;font-weight:700;color:#0A2624;">2,000</div>
            <div style="background:#fff;border:1.5px solid rgba(21,79,75,.12);border-radius:10px;padding:8px;text-align:center;font-size:11px;font-weight:700;color:#0A2624;">3,000</div>
            <div style="background:#fff;border:1.5px solid rgba(21,79,75,.12);border-radius:10px;padding:8px;text-align:center;font-size:11px;font-weight:700;color:#0A2624;">5,000</div>
            <div style="background:#fff;border:1.5px solid rgba(21,79,75,.12);border-radius:10px;padding:8px;text-align:center;font-size:11px;font-weight:700;color:#0A2624;">Custom</div>
          </div>
        </div>

        <div style="background:#F4F6F5;border-radius:12px;padding:12px;">
          <div style="font-size:11px;font-weight:700;color:#154F4B;margin-bottom:8px;">CBS Cost Breakdown Summary Box (live-computed)</div>
          <div style="background:#fff;border:1.5px solid rgba(21,79,75,.12);border-radius:14px;padding:12px;">
            <div style="display:flex;justify-content:space-between;font-size:11px;color:#52716E;margin-bottom:5px;"><span>Share Capital (1 share):</span><b style="color:#0A2624;">ETB 1,000</b></div>
            <div style="display:flex;justify-content:space-between;font-size:11px;color:#52716E;margin-bottom:5px;"><span>Admission Fee:</span><b style="color:#0A2624;">ETB 200</b></div>
            <div style="display:flex;justify-content:space-between;font-size:11px;color:#52716E;margin-bottom:8px;"><span>Initial Savings Deposit:</span><b style="color:#0A2624;">ETB 1,000</b></div>
            <div style="display:flex;justify-content:space-between;border-top:1px dashed rgba(21,79,75,.16);padding-top:8px;">
              <span style="font-size:12px;font-weight:800;color:#154F4B;">TOTAL PAYABLE:</span>
              <span style="font-family:'Space Grotesk';font-size:18px;font-weight:900;color:#154F4B;">ETB 2,200</span>
            </div>
          </div>
          <div style="font-size:10px;color:#52716E;margin-top:6px;">Function <code>calcCBS()</code> updates live as shares/savings selection changes</div>
        </div>
      </div>
    </div>
  </div>

  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 6 of 22</div>
  </div>
</div>

<!-- PAGE 9: PASSBOOK & LOGIN -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">04</div>
    <div>
      <div class="section-title">Digital Passbook &amp; Member Login</div>
      <div class="section-sub">CBS passbook issued after registration · returning user biometric authentication</div>
    </div>
  </div>

  <div style="display:flex;gap:16px;margin-top:16px;">
    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#154F4B;margin-bottom:12px;">📒 Digital Passbook Screen (stepPassbook)</div>
        <div style="font-size:12px;color:#52716E;line-height:1.65;margin-bottom:12px;">
          The final step of registration. A full-screen white card with a glowing emerald congratulations banner. Displays the officially issued CBS passbook data. The user can proceed to the main dashboard or access their passbook later from the Profile tab.
        </div>
        <table class="spec-table">
          <tr><th>Field Displayed</th><th>Source</th></tr>
          <tr><td>Passbook Code</td><td>Generated: <code>VTX-CBS-XXXX</code></td></tr>
          <tr><td>Member Name</td><td><code>appState.member.fullName</code></td></tr>
          <tr><td>Member Number</td><td>Generated: <code>VTX-M-2026-XXXX</code></td></tr>
          <tr><td>Branch Assignment</td><td>Bole Main Branch · Desk #04</td></tr>
          <tr><td>Issue Date</td><td>Today's date (live)</td></tr>
          <tr><td>Share Capital</td><td>Computed from Step 6 selection</td></tr>
          <tr><td>Monthly Pledge</td><td>Selected savings amount</td></tr>
        </table>
        <div style="background:rgba(0,200,100,.08);border-radius:12px;padding:12px;margin-top:12px;">
          <div style="font-size:11px;font-weight:700;color:#007D3E;margin-bottom:4px;">Payment Methods Supported</div>
          <div style="display:flex;flex-wrap:wrap;gap:6px;margin-top:4px;">
            <span class="tag tag-teal">Telebirr SuperApp</span>
            <span class="tag tag-teal">CBE Birr</span>
            <span class="tag tag-teal">M-PESA Ethiopia</span>
            <span class="tag tag-teal">Amole Digital</span>
            <span class="tag tag-teal">Commercial Bank</span>
          </div>
        </div>
      </div>
    </div>

    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#154F4B;margin-bottom:12px;">🔐 Member Login (Returning User)</div>
        <div style="font-size:12px;color:#52716E;line-height:1.65;margin-bottom:12px;">
          When <code>initLifecycle()</code> detects a registered member in localStorage, it auto-opens the full-screen member login sheet instead of showing the hero screen. This ensures members are always authenticated before accessing the dashboard.
        </div>
        <table class="spec-table">
          <tr><th>Login Element</th><th>Details</th></tr>
          <tr><td>Member greeting</td><td>Shows "Welcome back, [Name]!"</td></tr>
          <tr><td>Password field</td><td>Text input with show/hide toggle</td></tr>
          <tr><td>Biometric button</td><td>Touch ID / Fingerprint (openFingerprintAuth())</td></tr>
          <tr><td>Forgot password link</td><td>Shows toast notification with branch contact</td></tr>
          <tr><td>Success action</td><td>Opens full dashboard (openDashboard())</td></tr>
        </table>

        <div class="card" style="background:linear-gradient(135deg,#071E1D,#0A2624);margin-top:12px;padding:16px;">
          <div style="font-weight:800;font-size:13px;color:#fff;margin-bottom:8px;">👆 Biometric Touch ID Dialog</div>
          <div style="font-size:11px;color:rgba(255,255,255,.75);line-height:1.6;">
            Apple Touch ID–style modal with animated fingerprint scanner SVG. Shows scanning laser animation (green pulse). After 1.5s simulated delay, transitions to success state: checkmark SVG with "Authentication Successful" message. Auto-closes and opens dashboard.
          </div>
          <div style="display:flex;gap:8px;margin-top:10px;flex-wrap:wrap;">
            <span class="tag tag-mint">Scanning state: green pulse laser</span>
            <span class="tag tag-mint">Success: checkmark + fade-in</span>
          </div>
        </div>
      </div>
    </div>
  </div>

  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 9 of 22</div>
  </div>
</div>

<!-- PAGE 10: DASHBOARD HOME TAB -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">05</div>
    <div>
      <div class="section-title">Dashboard — Home Tab</div>
      <div class="section-sub">Main member dashboard: balance card, services, credit widget &amp; activity feed</div>
    </div>
  </div>

  <div class="highlight-box" style="margin-top:14px;">
    <div class="highlight-box-title">🏠 Dashboard Overview</div>
    <p>The full-screen dashboard replaces the phone's hero view after login. It is divided into 4 bottom-navigation tabs. The Home tab is the primary financial hub, showing real-time balances, quick service actions, advertising carousel, credit capacity, and a filterable transaction history.</p>
  </div>

  <div style="display:flex;gap:16px;margin-top:16px;">
    <div style="flex:2;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:12px;">🃏 Hero Balance Card (Switcher)</div>
        <div style="font-size:12px;color:#52716E;line-height:1.6;margin-bottom:10px;">
          A premium dark-teal digital card styled like a physical bank card with EMV chip details. Has a tab switcher between <strong>Savings</strong> and <strong>Shares</strong> views. Balance can be hidden/shown with the eye-icon privacy toggle.
        </div>
        <table class="spec-table">
          <tr><th>Element</th><th>Details</th></tr>
          <tr><td>Balance Display</td><td>Shows ETB amount (e.g. "ETB 1,000.00") or "••••" if hidden</td></tr>
          <tr><td>Tab Switcher</td><td>Savings / Shares — calls <code>switchHeroCard()</code></td></tr>
          <tr><td>Privacy Toggle</td><td>Eye icon — calls <code>toggleBalancePrivacy()</code></td></tr>
          <tr><td>Status Pill</td><td>"Active Member · 8.5% p.a." or "12% Dividend Yield"</td></tr>
          <tr><td>Card Number</td><td>Masked: "SAV •••• 8841" or "SHR •••• 8841"</td></tr>
        </table>

        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-top:14px;margin-bottom:12px;">📢 Ad Campaign Carousel</div>
        <div style="font-size:12px;color:#52716E;line-height:1.6;margin-bottom:8px;">Auto-scrolling banner carousel (3 slides). Each slide is a clickable image that opens a relevant service modal. Pagination dots below for manual navigation. Auto-advances every 4 seconds (<code>initAdCarousel()</code>).</div>
        <div style="display:flex;gap:8px;">
          <div style="flex:1;background:linear-gradient(135deg,#071E1D,#154F4B);border-radius:10px;padding:10px;text-align:center;">
            <div style="font-size:10px;color:rgba(255,255,255,.7);">Slide 1</div>
            <div style="font-size:11px;font-weight:700;color:#53FE7A;">0.5% Daily Yield</div>
            <div style="font-size:9px;color:rgba(255,255,255,.5);">Opens: Deposit Modal</div>
          </div>
          <div style="flex:1;background:linear-gradient(135deg,#154F4B,#0A2624);border-radius:10px;padding:10px;text-align:center;">
            <div style="font-size:10px;color:rgba(255,255,255,.7);">Slide 2</div>
            <div style="font-size:11px;font-weight:700;color:#53FE7A;">ETB 500 Bonus</div>
            <div style="font-size:9px;color:rgba(255,255,255,.5);">Opens: Share Deposit</div>
          </div>
          <div style="flex:1;background:linear-gradient(135deg,#0A2624,#071E1D);border-radius:10px;padding:10px;text-align:center;">
            <div style="font-size:10px;color:rgba(255,255,255,.7);">Slide 3</div>
            <div style="font-size:11px;font-weight:700;color:#53FE7A;">3x Instant Credit</div>
            <div style="font-size:9px;color:rgba(255,255,255,.5);">Opens: Loan Modal</div>
          </div>
        </div>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">⚡ 6 Core Service Tiles Grid</div>
        <div style="display:grid;grid-template-columns:repeat(3,1fr);gap:10px;">
          <div style="background:#EBF4F2;border-radius:12px;padding:10px;text-align:center;">
            <div style="font-size:18px;">＋</div>
            <div style="font-size:11px;font-weight:800;color:#154F4B;">Deposit</div>
            <div style="font-size:9px;color:#007D3E;background:rgba(0,200,100,.12);padding:1px 6px;border-radius:9999px;margin-top:4px;display:inline-block;">0% Fee</div>
          </div>
          <div style="background:#EBF4F2;border-radius:12px;padding:10px;text-align:center;">
            <div style="font-size:18px;">⚡</div>
            <div style="font-size:11px;font-weight:800;color:#154F4B;">Instant Credit</div>
            <div style="font-size:9px;color:#007D3E;background:rgba(0,200,100,.12);padding:1px 6px;border-radius:9999px;margin-top:4px;display:inline-block;">30 Sec</div>
          </div>
          <div style="background:#EBF4F2;border-radius:12px;padding:10px;text-align:center;">
            <div style="font-size:18px;">💳</div>
            <div style="font-size:11px;font-weight:800;color:#154F4B;">Loans</div>
            <div style="font-size:9px;color:#007D3E;background:rgba(0,200,100,.12);padding:1px 6px;border-radius:9999px;margin-top:4px;display:inline-block;">8 Types</div>
          </div>
          <div style="background:#EBF4F2;border-radius:12px;padding:10px;text-align:center;">
            <div style="font-size:18px;">🎁</div>
            <div style="font-size:11px;font-weight:800;color:#154F4B;">Win &amp; Earn</div>
            <div style="font-size:9px;color:#007D3E;background:rgba(0,200,100,.12);padding:1px 6px;border-radius:9999px;margin-top:4px;display:inline-block;">ETB 500+</div>
          </div>
          <div style="background:#EBF4F2;border-radius:12px;padding:10px;text-align:center;">
            <div style="font-size:18px;">📊</div>
            <div style="font-size:11px;font-weight:800;color:#154F4B;">Dividends</div>
            <div style="font-size:9px;color:#007D3E;background:rgba(0,200,100,.12);padding:1px 6px;border-radius:9999px;margin-top:4px;display:inline-block;">12% Yield</div>
          </div>
          <div style="background:#EBF4F2;border-radius:12px;padding:10px;text-align:center;">
            <div style="font-size:18px;">🏦</div>
            <div style="font-size:11px;font-weight:800;color:#154F4B;">Savings</div>
            <div style="font-size:9px;color:#007D3E;background:rgba(0,200,100,.12);padding:1px 6px;border-radius:9999px;margin-top:4px;display:inline-block;">3 Plans</div>
          </div>
        </div>
      </div>
    </div>

    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">💰 Credit Capacity Widget</div>
        <div style="font-size:12px;color:#52716E;line-height:1.6;margin-bottom:10px;">Tappable card showing pre-approved 3x borrowing limit. Live gauge progress bar showing available vs. used credit percentage.</div>
        <div style="background:linear-gradient(135deg,#071E1D,#154F4B);border-radius:16px;padding:14px;color:#fff;">
          <div style="font-size:9px;text-transform:uppercase;letter-spacing:.06em;color:rgba(255,255,255,.65);">Pre-Approved 3x Credit</div>
          <div style="font-family:'Space Grotesk';font-size:26px;font-weight:800;color:#53FE7A;margin:4px 0;">ETB 3,000.00</div>
          <div style="font-size:10px;color:rgba(255,255,255,.75);">9.5% p.a. fixed rate</div>
          <div style="background:rgba(255,255,255,.15);border-radius:9999px;height:5px;margin-top:10px;overflow:hidden;">
            <div style="width:60%;height:100%;background:#53FE7A;border-radius:9999px;"></div>
          </div>
          <div style="font-size:9px;color:rgba(255,255,255,.65);margin-top:4px;">60% Available</div>
        </div>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">📋 Recent Activity Feed</div>
        <div style="font-size:12px;color:#52716E;line-height:1.5;margin-bottom:10px;">Filterable transaction list with 4 category chips: All, Savings, Shares, Loans. Each transaction row shows icon, title, amount (green = in, red = out), and tapping opens the Transaction Receipt modal.</div>
        <div style="display:flex;gap:6px;margin-bottom:10px;flex-wrap:wrap;">
          <span class="tag tag-teal">All</span>
          <span class="tag tag-green">Savings</span>
          <span class="tag tag-teal">Shares</span>
          <span class="tag tag-teal">Loans</span>
        </div>
        <div style="display:flex;flex-direction:column;gap:6px;">
          <div style="background:#F8FAF9;border-radius:10px;padding:9px 12px;display:flex;justify-content:space-between;align-items:center;font-size:11px;">
            <div>
              <div style="font-weight:700;color:#0A2624;">Savings Deposit</div>
              <div style="color:#52716E;font-size:9.5px;">Today · 10:45 AM</div>
            </div>
            <div style="color:#007D3E;font-weight:800;">+ETB 1,000</div>
          </div>
          <div style="background:#F8FAF9;border-radius:10px;padding:9px 12px;display:flex;justify-content:space-between;align-items:center;font-size:11px;">
            <div>
              <div style="font-weight:700;color:#0A2624;">Share Capital</div>
              <div style="color:#52716E;font-size:9.5px;">Today · 10:44 AM</div>
            </div>
            <div style="color:#C0392B;font-weight:800;">−ETB 1,000</div>
          </div>
          <div style="background:#F8FAF9;border-radius:10px;padding:9px 12px;display:flex;justify-content:space-between;align-items:center;font-size:11px;">
            <div>
              <div style="font-weight:700;color:#0A2624;">Admission Fee</div>
              <div style="color:#52716E;font-size:9.5px;">Today · 10:43 AM</div>
            </div>
            <div style="color:#C0392B;font-weight:800;">−ETB 200</div>
          </div>
        </div>
      </div>
    </div>
  </div>

  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 10 of 22</div>
  </div>
</div>

<!-- PAGE: PROFILE TAB -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">08</div>
    <div>
      <div class="section-title">Dashboard — Profile &amp; Settings Tab</div>
      <div class="section-sub">4 sub-tabs: Profile · Ranking · Settings · About &amp; Branches</div>
    </div>
  </div>

  <div style="display:flex;gap:16px;margin-top:16px;">
    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">👤 Profile Sub-Tab</div>
        <table class="spec-table">
          <tr><th>Element</th><th>Details</th></tr>
          <tr><td>Avatar ring</td><td>Gradient circle with first initial of name, teal border with mint glow</td></tr>
          <tr><td>Member Name</td><td>Full name from registration</td></tr>
          <tr><td>Member ID</td><td>Monospace: VTX-M-2026-XXXX</td></tr>
          <tr><td>Fayda badge</td><td>"✓ Fayda Verified Identity" pill</td></tr>
          <tr><td>Phone</td><td>Registered phone number</td></tr>
          <tr><td>Nominee</td><td>Name + relationship</td></tr>
          <tr><td>Branch</td><td>Bole Main Desk #04</td></tr>
          <tr><td>CBS status</td><td>"CBS V2 Connected" in green</td></tr>
        </table>
        <div style="display:flex;flex-direction:column;gap:6px;margin-top:10px;">
          <div style="background:#EBF4F2;border-radius:10px;padding:10px;font-size:11px;font-weight:700;color:#154F4B;">📒 View Official E-Passbook → opens Passbook Modal</div>
          <div style="background:#F4F6F5;border-radius:10px;padding:10px;font-size:11px;font-weight:700;color:#0A2624;">🔒 Lock Session → opens Member Login again</div>
          <div style="font-size:10px;color:#52716E;text-align:center;margin-top:4px;">Reset Demo Data (clears localStorage, restarts app)</div>
        </div>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">🏆 Ranking &amp; Prestige Sub-Tab</div>
        <table class="spec-table">
          <tr><th>Element</th><th>Value</th></tr>
          <tr><td>Tier</td><td>Level 4 · Emerald</td></tr>
          <tr><td>XP Progress</td><td>2,850 / 3,500 XP (81%) → Diamond</td></tr>
          <tr><td>Circular gauge</td><td>SVG radial progress: 81% arc in mint</td></tr>
          <tr><td>Savings streak</td><td>6-month bar chart (Jun–Nov, 100%)</td></tr>
          <tr><td>Member rank</td><td>#142 of all members</td></tr>
          <tr><td>Standing</td><td>Top 2%</td></tr>
          <tr><td>Credit score</td><td>98 / 100</td></tr>
        </table>
        <div style="margin-top:10px;font-size:11px;color:#52716E;">Unlocked perks: 3x borrowing · +0.5% dividend booster · 30-sec priority processing · zero CBS fees</div>
      </div>
    </div>

    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">⚙️ Settings Sub-Tab</div>
        <table class="spec-table">
          <tr><th>Setting</th><th>Options</th></tr>
          <tr><td>Theme</td><td>Light Mode / Vertex Dark (full dark-mode CSS theme toggle via <code>setAppTheme()</code>)</td></tr>
          <tr><td>Language</td><td>🇬🇧 English / 🇪🇹 አማርኛ (Amharic) / Afaan Oromoo — calls <code>setAppLanguage()</code>, persisted to localStorage</td></tr>
          <tr><td>Notifications</td><td>Toggle switch for push notifications</td></tr>
          <tr><td>Biometrics</td><td>Toggle for fingerprint login</td></tr>
          <tr><td>Privacy</td><td>Toggle for balance privacy mode</td></tr>
        </table>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">📍 About &amp; Branches Sub-Tab</div>
        <div style="font-size:12px;color:#52716E;margin-bottom:10px;line-height:1.6;">Interactive GPS map mockup showing 5 Vertex SACCO branch locations in Addis Ababa. Clicking any branch pin or dock pill calls <code>openBranchGps(key)</code> which opens the actual Google Maps URL in a new tab.</div>
        <table class="spec-table">
          <tr><th>Branch</th><th>Location</th></tr>
          <tr><td>Bole Main HQ</td><td>Edna Mall Plaza · 8.9983°N, 38.7876°E</td></tr>
          <tr><td>Kazanchis</td><td>Niger St Financial District · 9.0175°N</td></tr>
          <tr><td>Piassa Heritage</td><td>Churchill Ave · 9.0345°N</td></tr>
          <tr><td>Mexico Square</td><td>Genete Plaza · 9.0108°N</td></tr>
          <tr><td>Megenagna Express</td><td>Marathon Motor · 9.0221°N</td></tr>
        </table>
        <div style="margin-top:8px;">
          <span class="tag tag-teal">openBranchGps(key)</span>
          <span class="tag tag-green">openAllBranchesGoogleMaps()</span>
        </div>
      </div>
    </div>
  </div>

  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 13 of 22</div>
  </div>
</div>

<!-- PAGE: SERVICE MODALS -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">09</div>
    <div>
      <div class="section-title">All Service Modals &amp; Bottom-Sheet Drawers</div>
      <div class="section-sub">12 modal drawers — each accessible from service tiles or dashboard actions</div>
    </div>
  </div>

  <div style="display:grid;grid-template-columns:1fr 1fr;gap:14px;margin-top:16px;">

    <div class="modal-card">
      <div class="modal-card-icon">＋</div>
      <div>
        <div class="modal-card-title">1. Deposit Modal (openDepositModal)</div>
        <div class="modal-card-desc">Select target: Savings or Shares. Enter amount. Choose payment method (Telebirr, CBE Birr, M-PESA, Amole, Bank). Payment confirmation card shows rate badge and amount. Triggers <code>openTxReceipt()</code> on confirm.</div>
        <span class="tag tag-green" style="margin-top:6px;display:inline-block;">0% processing fee</span>
      </div>
    </div>

    <div class="modal-card">
      <div class="modal-card-icon">⚡</div>
      <div>
        <div class="modal-card-title">2. Instant Loan Modal (openLoanModal)</div>
        <div class="modal-card-desc">Pre-approved 3x credit calculator. Slider/input for loan amount (up to limit). Shows monthly installment, interest, and total repayable. Apply button submits. Processes in 30 seconds. Live calculation based on 9.5% p.a. fixed rate.</div>
        <span class="tag tag-teal" style="margin-top:6px;display:inline-block;">30-second approval</span>
      </div>
    </div>

    <div class="modal-card">
      <div class="modal-card-icon">💳</div>
      <div>
        <div class="modal-card-title">3. Loan Catalog Modal (openLoanCatalogModal)</div>
        <div class="modal-card-desc">Full catalog of 8 cooperative loan products: Emergency Rapid (9.5%), Personal Development (10.5%), Education Advance (9.0%), Housing Improvement, Business Growth, Agriculture, Vehicle, and Wedding. Each row shows rate, term, and eligibility badge.</div>
        <span class="tag tag-teal" style="margin-top:6px;display:inline-block;">8 loan types</span>
      </div>
    </div>

    <div class="modal-card">
      <div class="modal-card-icon">🎁</div>
      <div>
        <div class="modal-card-title">4. Win &amp; Earn / Affiliate Modal (openWinAndEarnModal)</div>
        <div class="modal-card-desc">Affiliate rewards system. Shows personal promo code (VTX-WIN8841). One-tap copy + share via SMS/WhatsApp. Redeem coupon from friends. Shows referral feed with names, bonus amounts, and join timestamps. ETB 100 on registration + ETB 500 on funding.</div>
        <span class="tag tag-mint" style="margin-top:6px;display:inline-block;">ETB 500+ per referral</span>
      </div>
    </div>

    <div class="modal-card">
      <div class="modal-card-icon">📊</div>
      <div>
        <div class="modal-card-title">5. Dividend Calculator (openDividendModal)</div>
        <div class="modal-card-desc">Shows current 12.0% annual dividend rate declared by SACCO Board for 2026. Displays owned shares count and estimated annual payout (ETB 120 per share). "Buy More Shares" button links to Share Deposit modal.</div>
        <span class="tag tag-green" style="margin-top:6px;display:inline-block;">12% p.a. projected</span>
      </div>
    </div>

    <div class="modal-card">
      <div class="modal-card-icon">🏦</div>
      <div>
        <div class="modal-card-title">6. Savings Accounts Modal (openSavingsAccountsModal)</div>
        <div class="modal-card-desc">Three savings plan cards: (1) Member Regular Savings 8.5% — compulsory monthly pledge; (2) Kids Future Savings 9.5% — for children's education; (3) Voluntary Flexible 7.5% — instant withdrawable. Tap any card to open deposit flow.</div>
        <span class="tag tag-teal" style="margin-top:6px;display:inline-block;">3 savings plans</span>
      </div>
    </div>

    <div class="modal-card">
      <div class="modal-card-icon">📒</div>
      <div>
        <div class="modal-card-title">7. E-Passbook Modal (openPassbookModal)</div>
        <div class="modal-card-desc">Digital CBS passbook showing member name, member ID, branch, all account types (savings, shares, emergency fund), balances, issue date, and complete transaction history with amounts and references. Styled as an official document with Vertex branding.</div>
        <span class="tag tag-teal" style="margin-top:6px;display:inline-block;">Full transaction history</span>
      </div>
    </div>

    <div class="modal-card">
      <div class="modal-card-icon">🤝</div>
      <div>
        <div class="modal-card-title">8. Peer Guarantor Modal (openGuarantorModal)</div>
        <div class="modal-card-desc">For loan guarantor requirements. Shows guarantor information card and an "Invite / Request Peer Guarantor" action that copies the invite code to clipboard and shows a toast notification.</div>
        <span class="tag tag-teal" style="margin-top:6px;display:inline-block;">Peer-to-peer guarantee</span>
      </div>
    </div>

    <div class="modal-card">
      <div class="modal-card-icon">🏢</div>
      <div>
        <div class="modal-card-title">9. Branch Desk Modal (openDeskModal)</div>
        <div class="modal-card-desc">Shows assigned branch liaison details: Bole Main Branch · Desk #04. Officer: Marta Haile (Senior MRO). Phone: +251 11 662 9000 / 8820 Toll-Free. Hours: Mon–Sat 8:00–17:30. "Call Branch Officer" action button.</div>
        <span class="tag tag-teal" style="margin-top:6px;display:inline-block;">In-person support info</span>
      </div>
    </div>

    <div class="modal-card">
      <div class="modal-card-icon">🧾</div>
      <div>
        <div class="modal-card-title">10. Transaction Receipt Modal (openTxReceipt)</div>
        <div class="modal-card-desc">Formal receipt after any deposit/payment. Shows: amount, title, transaction ID, payment channel (Telebirr), reference code (TB-XXXXXXXX), timestamp, and core banking ledger account. "Share / Download Receipt" action saves to device.</div>
        <span class="tag tag-green" style="margin-top:6px;display:inline-block;">Auto-opens post-transaction</span>
      </div>
    </div>

    <div class="modal-card">
      <div class="modal-card-icon">🔔</div>
      <div>
        <div class="modal-card-title">11. Notifications Drawer (openNotifDrawer)</div>
        <div class="modal-card-desc">Notification center with 3 announcement cards: Dividend Declared (12%), Credit Facility Pre-Approved, and Welcome to SACCO. Tapping a card opens the detail popout (openNotifPopout) with full message, metadata, and action button linking to the relevant feature.</div>
        <span class="tag tag-teal" style="margin-top:6px;display:inline-block;">3 notification types</span>
      </div>
    </div>

    <div class="modal-card">
      <div class="modal-card-icon">🤖</div>
      <div>
        <div class="modal-card-title">12. Vertex Intelligence AI Chat (openAiAssistantModal)</div>
        <div class="modal-card-desc">Full AI assistant with animated bot character (blinking eyes, floating motion, antenna jewel glow). Quick-prompt chips: Loan Limit, Savings 8.5%, Win ETB 500, Dividends 12%. Chat thread with bot + user bubbles. Smart keyword-matched responses with action buttons.</div>
        <span class="tag tag-mint" style="margin-top:6px;display:inline-block;">Real-time AI responses</span>
      </div>
    </div>

  </div>

  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 14 of 22</div>
  </div>
</div>

<!-- PAGE: AI ASSISTANT DETAIL -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">10</div>
    <div>
      <div class="section-title">Vertex Intelligence — AI Chat Assistant</div>
      <div class="section-sub">Apple Siri Pro–inspired smart financial concierge with animated bot character</div>
    </div>
  </div>

  <div class="highlight-box" style="margin-top:14px;">
    <div class="highlight-box-title">🤖 AI Assistant Overview</div>
    <p>The Vertex Intelligence AI Assistant is accessible via the floating teal button in the bottom-right of the dashboard. It features a fully animated robot character, quick-prompt chip carousel, real-time chat thread, and a keyword-matching smart response engine. The UI is inspired by Apple Intelligence / Siri Pro aesthetic with frosted-glass surfaces and an emerald glow character design.</p>
  </div>

  <div style="display:flex;gap:16px;margin-top:16px;">
    <div style="flex:2;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:12px;">🎭 AI Bot Character Design</div>
        <table class="spec-table">
          <tr><th>Element</th><th>Animation</th><th>Details</th></tr>
          <tr><td>Bot floating</td><td><code>botFloat</code> 3.2s ease-in-out</td><td>Gentle up-down hover effect</td></tr>
          <tr><td>Eye blinking</td><td><code>botEyeBlink</code> 3.8s infinite</td><td>Both eyes close briefly at 96% keyframe</td></tr>
          <tr><td>Antenna jewel</td><td><code>jewelGlow</code> 2.4s alternate</td><td>Mint green drop-shadow pulse</td></tr>
          <tr><td>Aura ring</td><td><code>botAuraPulse</code> 3s alternate</td><td>Radial gradient glow around avatar</td></tr>
          <tr><td>Sparkle icon</td><td><code>aiSparkleSpin</code> 4s</td><td>✦ rotates 180° at 50% keyframe</td></tr>
        </table>

        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-top:14px;margin-bottom:10px;">💬 Smart Response Engine</div>
        <table class="spec-table">
          <tr><th>Keywords</th><th>Response Topic</th><th>Action Button</th></tr>
          <tr><td>loan, credit, borrow</td><td>ETB 3,000 pre-approved at 9.5% with 8 loan types</td><td>Explore 8 Loan Types →</td></tr>
          <tr><td>saving, yield, interest</td><td>8.5% compound, Kids 9.5%, Flexible 7.5%</td><td>View Savings Plans →</td></tr>
          <tr><td>dividend, share</td><td>12% annual yield, ETB 120/share/year</td><td>Manage Shares &amp; Yield →</td></tr>
          <tr><td>win, earn, bonus, affiliate</td><td>Invite with code VTX-WIN8841 for ETB 500+</td><td>Open Win &amp; Earn Hub →</td></tr>
          <tr><td>rank, level, prestige, diamond</td><td>Level 4 Emerald, 2850/3500 XP, 650 to Diamond</td><td>View Prestige Ranking →</td></tr>
          <tr><td>(default)</td><td>Overview of all 6 core facilities</td><td>—</td></tr>
        </table>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">⚡ Quick Prompt Chips</div>
        <div style="display:flex;flex-wrap:wrap;gap:8px;">
          <div style="background:#fff;border:1px solid rgba(21,79,75,.13);border-radius:9999px;padding:6px 12px;font-size:11px;font-weight:700;display:flex;align-items:center;gap:6px;">
            <span style="width:18px;height:18px;border-radius:50%;background:rgba(83,254,122,.18);display:inline-flex;align-items:center;justify-content:center;color:#00C864;font-size:9px;">⚡</span>
            Loan Limit
          </div>
          <div style="background:#fff;border:1px solid rgba(21,79,75,.13);border-radius:9999px;padding:6px 12px;font-size:11px;font-weight:700;display:flex;align-items:center;gap:6px;">
            <span style="width:18px;height:18px;border-radius:50%;background:rgba(83,254,122,.18);display:inline-flex;align-items:center;justify-content:center;color:#00C864;font-size:9px;">📈</span>
            Savings 8.5%
          </div>
          <div style="background:#fff;border:1px solid rgba(21,79,75,.13);border-radius:9999px;padding:6px 12px;font-size:11px;font-weight:700;display:flex;align-items:center;gap:6px;">
            <span style="width:18px;height:18px;border-radius:50%;background:rgba(83,254,122,.18);display:inline-flex;align-items:center;justify-content:center;color:#00C864;font-size:9px;">🎁</span>
            Win ETB 500
          </div>
          <div style="background:#fff;border:1px solid rgba(21,79,75,.13);border-radius:9999px;padding:6px 12px;font-size:11px;font-weight:700;display:flex;align-items:center;gap:6px;">
            <span style="width:18px;height:18px;border-radius:50%;background:rgba(83,254,122,.18);display:inline-flex;align-items:center;justify-content:center;color:#00C864;font-size:9px;">💎</span>
            Dividends 12%
          </div>
        </div>
        <div style="font-size:11px;color:#52716E;margin-top:8px;">Each chip calls <code>sendAiQuickPrompt(text)</code> which fills the input and immediately calls <code>submitAiChat()</code>. 450ms typing indicator shows before response.</div>
      </div>
    </div>

    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">💬 Chat Bubble Styles</div>
        <div style="display:flex;flex-direction:column;gap:10px;">
          <div>
            <div style="font-size:10px;font-weight:700;color:#52716E;margin-bottom:4px;">BOT MESSAGE (left-aligned)</div>
            <div style="background:rgba(246,250,248,.96);border:0.5px solid rgba(21,79,75,.12);border-radius:18px;border-bottom-left-radius:4px;padding:11px 14px;font-size:12px;line-height:1.48;max-width:85%;">
              You have <strong>ETB 1,000.00</strong> active savings.
              <div style="display:inline-flex;align-items:center;gap:5px;background:rgba(83,254,122,.15);border:0.5px solid rgba(83,254,122,.35);color:#072320;padding:3px 8px;border-radius:9999px;font-size:10.5px;font-weight:700;margin-top:5px;">⚡ Pre-Approved: <strong>ETB 3,000</strong></div>
            </div>
          </div>
          <div style="display:flex;justify-content:flex-end;">
            <div>
              <div style="font-size:10px;font-weight:700;color:#52716E;margin-bottom:4px;text-align:right;">USER MESSAGE (right-aligned)</div>
              <div style="background:linear-gradient(135deg,#154F4B,#072320);color:#fff;border-radius:18px;border-bottom-right-radius:4px;padding:11px 14px;font-size:12px;line-height:1.48;max-width:85%;box-shadow:0 4px 14px rgba(7,35,32,.18);">
                Check my loan limit
              </div>
            </div>
          </div>
        </div>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">🔵 Floating AI Button</div>
        <div style="font-size:12px;color:#52716E;line-height:1.6;margin-bottom:10px;">Fixed position bottom-right of dashboard. Teal gradient pill with animated sparkle icon and "Ask AI" label. Hides automatically when any modal is open (<code>.ai-modal-hidden</code> class).</div>
        <div style="display:inline-flex;align-items:center;gap:8px;background:linear-gradient(135deg,#0E3A36,#154F4B);border:1px solid rgba(83,254,122,.4);border-radius:9999px;padding:10px 16px;color:#fff;font-size:12px;font-weight:700;box-shadow:0 8px 24px rgba(0,0,0,.35),0 0 16px rgba(83,254,122,.25);">
          <span style="color:#53FE7A;">✦</span> Ask AI
        </div>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">⌨️ Chat Input Bar</div>
        <div style="display:flex;align-items:center;gap:10px;background:#F4F6F5;border:1px solid rgba(21,79,75,.12);border-radius:9999px;padding:5px 6px 5px 14px;">
          <span style="color:#00C864;font-size:14px;">✦</span>
          <span style="flex:1;font-size:13px;color:#7A918E;">Ask Vertex AI anything...</span>
          <div style="width:33px;height:33px;border-radius:50%;background:#0D2E2B;color:#53FE7A;display:flex;align-items:center;justify-content:center;font-size:12px;">→</div>
        </div>
        <div style="font-size:10px;color:#52716E;margin-top:6px;">Focus: white bg · emerald border · 3px mint glow ring · lifts 1px</div>
      </div>
    </div>
  </div>

  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 18 of 22</div>
  </div>
</div>

<!-- PAGE: STATE MACHINE -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">12</div>
    <div>
      <div class="section-title">App State Machine &amp; Data Flow</div>
      <div class="section-sub">appState object structure, localStorage persistence, and lifecycle hooks</div>
    </div>
  </div>

  <div style="display:flex;gap:16px;margin-top:16px;">
    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">📦 appState Object Structure</div>
        <div style="background:#071E1D;border-radius:12px;padding:14px;font-family:ui-monospace,Menlo,monospace;font-size:11px;color:#53FE7A;line-height:1.7;overflow-x:auto;">
<pre style="margin:0;white-space:pre-wrap;">appState = {
  sheetHistory: [],      // navigation stack
  currentPane: null,     // active sheet ID
  channel: 'fayda',     // 'fayda' | 'manual'
  isRegistered: false,  // localStorage flag

  member: {
    fullName, phone,
    gender, dob, occupation,
    city, subcity,
    nomineeName, nomineeRel, nomineePhone,
    shares: 1,         // 1-50
    sharePrice: 1000,  // ETB per share
    regFee: 200,       // fixed admission
    monthlySavings,    // selected amount
    payMethod,         // payment channel
    password,          // hashed locally
    memberNumber       // VTX-M-2026-XXXX
  },

  dashboard: {
    activeTab: 'home',
    activeHeroCard: 'savings',
    isBalanceHidden: false,
    savingsBalance,
    sharesCount,
    sharePrice: 1000,
    activeLoan: 0,
    loanLimit,         // savings × 3
    depositTarget: 'savings',
    transactions: [ ...TxObject ]
  }
}</pre>
        </div>
      </div>
    </div>

    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">🔄 App Lifecycle Flow</div>
        <div style="display:flex;flex-direction:column;gap:6px;">
          <div style="background:#EBF4F2;border-radius:10px;padding:10px;font-size:11px;">
            <div style="font-weight:800;color:#154F4B;">1. Page Load</div>
            <div style="color:#52716E;margin-top:2px;"><code>initLifecycle()</code> reads localStorage. If <code>isRegistered=true</code> → skips hero, shows login. If not → shows hero landing.</div>
          </div>
          <div style="background:#EBF4F2;border-radius:10px;padding:10px;font-size:11px;">
            <div style="font-weight:800;color:#154F4B;">2. Registration</div>
            <div style="color:#52716E;margin-top:2px;">7-step sequential flow. Data accumulates in <code>appState.member</code>. Navigation stack managed by <code>openStepSheet(id)</code>.</div>
          </div>
          <div style="background:#EBF4F2;border-radius:10px;padding:10px;font-size:11px;">
            <div style="font-weight:800;color:#154F4B;">3. Submission</div>
            <div style="color:#52716E;margin-top:2px;"><code>submitFinalRegistration()</code> generates member ID, writes to localStorage, creates 3 initial transactions, opens passbook.</div>
          </div>
          <div style="background:#EBF4F2;border-radius:10px;padding:10px;font-size:11px;">
            <div style="font-weight:800;color:#154F4B;">4. Dashboard Session</div>
            <div style="color:#52716E;margin-top:2px;"><code>openDashboard()</code> transitions to full app. Session can be locked (<code>lockSessionPrompt()</code>) or reset (<code>demoResetFreshUser()</code>).</div>
          </div>
          <div style="background:rgba(0,200,100,.08);border-radius:10px;padding:10px;font-size:11px;">
            <div style="font-weight:800;color:#007D3E;">localStorage Keys</div>
            <div style="color:#52716E;margin-top:2px;"><code>vertex_sacco_member_state</code> — JSON of isRegistered + member object<br><code>VERTEX_APP_LANG</code> — 'en' | 'am' | 'om'</div>
          </div>
        </div>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">🧭 Navigation System</div>
        <table class="spec-table">
          <tr><th>Function</th><th>Action</th></tr>
          <tr><td><code>openStepSheet(id)</code></td><td>Push current sheet to history stack, animate new sheet</td></tr>
          <tr><td><code>closeStepSheet()</code></td><td>Pop history stack, return to previous or hero</td></tr>
          <tr><td><code>openDashboard()</code></td><td>Transition from onboarding to full dashboard view</td></tr>
          <tr><td><code>switchDashTab(tab)</code></td><td>Switch between home / accounts / loans / profile</td></tr>
          <tr><td><code>openMemberLoginSheet()</code></td><td>Show full-screen login (returning member)</td></tr>
        </table>
      </div>
    </div>
  </div>

  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 20 of 22</div>
  </div>
</div>

<!-- PAGE: FEATURE SPECIFICATION REFERENCE -->
<div class="pdf-page">
  <div class="section-header">
    <div class="section-num">13</div>
    <div>
      <div class="section-title">Complete Feature Specification Reference</div>
      <div class="section-sub">Financial parameters, rates, limits, and all configurable values</div>
    </div>
  </div>

  <div style="display:flex;gap:16px;margin-top:16px;">
    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">💰 Financial Parameters</div>
        <table class="spec-table">
          <tr><th>Parameter</th><th>Value</th></tr>
          <tr><td>Share Price</td><td>ETB 1,000 per share</td></tr>
          <tr><td>Shares Range</td><td>1 – 50 shares</td></tr>
          <tr><td>Admission Fee</td><td>ETB 200 (fixed)</td></tr>
          <tr><td>Min Monthly Savings</td><td>ETB 500</td></tr>
          <tr><td>Savings Yield</td><td>8.5% p.a. (compulsory)</td></tr>
          <tr><td>Kids Savings Yield</td><td>9.5% p.a.</td></tr>
          <tr><td>Flexible Savings Yield</td><td>7.5% p.a.</td></tr>
          <tr><td>Share Dividend</td><td>12.0% p.a. (2026 declared)</td></tr>
          <tr><td>Loan Multiplier</td><td>3.0x savings balance</td></tr>
          <tr><td>Emergency Loan Rate</td><td>9.5% p.a. fixed</td></tr>
          <tr><td>Personal Dev. Loan</td><td>10.5% p.a.</td></tr>
          <tr><td>Education Loan Rate</td><td>9.0% p.a.</td></tr>
          <tr><td>Deposit Processing Fee</td><td>0%</td></tr>
          <tr><td>Affiliate Reg. Bonus</td><td>ETB 100</td></tr>
          <tr><td>Affiliate Funding Bonus</td><td>ETB 500+</td></tr>
        </table>
      </div>
    </div>

    <div style="flex:1;">
      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">⚙️ Technical Specifications</div>
        <table class="spec-table">
          <tr><th>Spec</th><th>Value</th></tr>
          <tr><td>File type</td><td>Single HTML file (PWA)</td></tr>
          <tr><td>Total lines</td><td>11,620 lines</td></tr>
          <tr><td>File size</td><td>~438 KB</td></tr>
          <tr><td>Phone frame width</td><td>390px (iPhone 16 Pro)</td></tr>
          <tr><td>Phone frame height</td><td>780px</td></tr>
          <tr><td>Mobile breakpoint</td><td>440px (full-screen mode)</td></tr>
          <tr><td>Coin spin duration</td><td>8s cubic-bezier loop</td></tr>
          <tr><td>Sheet animation</td><td>0.45s cubic-bezier spring</td></tr>
          <tr><td>AI response delay</td><td>450ms (simulated typing)</td></tr>
          <tr><td>Clock update interval</td><td>10,000ms (10s)</td></tr>
          <tr><td>Ad carousel interval</td><td>4,000ms (4s)</td></tr>
          <tr><td>Toast duration</td><td>2,400ms</td></tr>
          <tr><td>Primary font</td><td>Plus Jakarta Sans (CDN)</td></tr>
          <tr><td>Display font</td><td>Space Grotesk (CDN)</td></tr>
          <tr><td>Ethiopic font</td><td>Noto Sans Ethiopic (CDN)</td></tr>
        </table>
      </div>

      <div class="card">
        <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:10px;">🌍 Multi-Language Support</div>
        <table class="spec-table">
          <tr><th>Language</th><th>Code</th><th>Flag</th></tr>
          <tr><td>English</td><td>en</td><td>🇬🇧</td></tr>
          <tr><td>አማርኛ (Amharic)</td><td>am</td><td>🇪🇹</td></tr>
          <tr><td>Afaan Oromoo</td><td>om</td><td>🇪🇹</td></tr>
        </table>
        <div style="font-size:11px;color:#52716E;margin-top:8px;">Language preference persisted to <code>VERTEX_APP_LANG</code> in localStorage. Toast confirms change in both languages.</div>
      </div>
    </div>
  </div>

  <!-- FINAL SUMMARY -->
  <div style="margin-top:16px;background:linear-gradient(135deg,#071E1D 0%,#154F4B 100%);border-radius:16px;padding:20px;color:#fff;">
    <div style="font-family:'Space Grotesk';font-size:16px;font-weight:800;margin-bottom:10px;">📋 Summary: What This App Covers</div>
    <div style="display:grid;grid-template-columns:repeat(3,1fr);gap:12px;font-size:11px;">
      <div>
        <div style="font-weight:700;color:#53FE7A;margin-bottom:4px;">Registration</div>
        <div style="color:rgba(255,255,255,.75);line-height:1.6;">7-step onboarding · Fayda + Phone OTP · Password · Personal · Address + Nominee · Shares/Savings · Authorization → Passbook</div>
      </div>
      <div>
        <div style="font-weight:700;color:#53FE7A;margin-bottom:4px;">Dashboard</div>
        <div style="color:rgba(255,255,255,.75);line-height:1.6;">4-tab app · Balance card · 6 service tiles · Ad carousel · Credit widget · Transaction feed · Passbook · Profile</div>
      </div>
      <div>
        <div style="font-weight:700;color:#53FE7A;margin-bottom:4px;">Smart Features</div>
        <div style="color:rgba(255,255,255,.75);line-height:1.6;">AI Chat Assistant · Biometric login · Dark mode · 3 languages · 5 branch GPS · Dividend calculator · Affiliate rewards</div>
      </div>
    </div>
  </div>

  <div class="pdf-footer">
    <div class="pdf-footer-brand">VERTEX SACCO · App Documentation</div>
    <div class="pdf-footer-page">Page 21 of 22</div>
  </div>
</div>
"""
    return write_html("Vertex_SACCO_App_Documentation.html", "Vertex SACCO App Documentation", body, width=794)


# ─────────────────────────────────────────────────────────────────────────────
# 2. PNG DIAGRAM HTML FILES  (each ~1200×900 or 1200×700 for screenshots)
# ─────────────────────────────────────────────────────────────────────────────

def build_png_01_hero():
    body = """
<style>
  body { background:#E8EEEC;padding:40px;width:1200px; }
  .title-bar { display:flex;align-items:center;gap:14px;margin-bottom:28px; }
  .title-badge { background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;padding:6px 16px;border-radius:9999px;font-size:12px;font-weight:800;letter-spacing:.04em; }
  .main-title  { font-family:'Space Grotesk';font-size:28px;font-weight:800;color:#0A2624; }
  .grid { display:grid;grid-template-columns:320px 1fr;gap:28px;align-items:start; }
  .phone-frame { width:280px;min-height:520px;background:#071E1D;border:8px solid #16181B;border-radius:40px;overflow:hidden;box-shadow:0 24px 60px rgba(0,0,0,.45);position:relative; }
  .phone-status { display:flex;justify-content:space-between;align-items:center;padding:10px 18px 4px;color:rgba(255,255,255,.8);font-size:10px;font-weight:700; }
  .phone-island { width:72px;height:16px;background:#000;border-radius:9999px;margin:0 auto 10px; }
  .hero-bg { background:linear-gradient(180deg,#071E1D,#0A2624,#0C3433);padding:16px;display:flex;flex-direction:column;align-items:center;text-align:center;gap:14px; }
  .coin-preview { width:80px;height:80px;border-radius:50%;background:linear-gradient(135deg,#154F4B,#0A2624);border:2px solid rgba(83,254,122,.5);display:flex;align-items:center;justify-content:center;box-shadow:0 0 30px rgba(83,254,122,.3); }
  .hero-t { font-family:'Space Grotesk';font-size:26px;font-weight:800;color:#fff; }
  .hero-s { font-size:11px;color:rgba(255,255,255,.8); }
  .chip-row { display:flex;gap:7px; }
  .chip-g { flex:1;background:rgba(255,255,255,.14);border:1px solid rgba(255,255,255,.3);border-radius:14px;padding:9px 4px;text-align:center; }
  .chip-g .ic { font-size:16px; }
  .chip-g .lb { font-size:9px;font-weight:700;color:#fff;margin-top:3px; }
  .btn-p { width:100%;padding:12px;background:linear-gradient(135deg,#1C645F,#154F4B);color:#fff;border-radius:9999px;font-size:12px;font-weight:800;border:0.5px solid rgba(255,255,255,.3);text-align:center; }
  .btn-s { width:100%;padding:11px;background:#fff;color:#154F4B;border-radius:9999px;font-size:12px;font-weight:700;text-align:center;box-shadow:0 6px 18px rgba(0,0,0,.2); }
  .annotation-list { display:flex;flex-direction:column;gap:14px; }
  .ann-item { display:flex;gap:14px;align-items:flex-start;background:#fff;border-radius:16px;padding:16px;box-shadow:0 2px 10px rgba(10,38,36,.06);border:0.5px solid rgba(21,79,75,.1); }
  .ann-letter { width:32px;height:32px;border-radius:50%;background:#154F4B;color:#fff;font-weight:800;font-size:14px;display:flex;align-items:center;justify-content:center;flex-shrink:0; }
  .ann-title { font-weight:800;font-size:13px;color:#0A2624;margin-bottom:3px; }
  .ann-desc  { font-size:11.5px;color:#52716E;line-height:1.5; }
</style>
<div class="title-bar">
  <span class="title-badge">SCREEN 01</span>
  <div>
    <div class="main-title">Hero Landing Screen</div>
    <div style="font-size:13px;color:#52716E;">Cinematic brand intro · 3D animated coin · dual-action CTA</div>
  </div>
</div>
<div class="grid">
  <div>
    <div class="phone-frame">
      <div class="phone-status">
        <span>16:39</span>
        <div style="width:60px;height:14px;background:#000;border-radius:9999px;margin:0 auto;position:absolute;left:50%;transform:translateX(-50%);top:14px;"></div>
        <span>📶 🔋</span>
      </div>
      <div class="hero-bg">
        <div style="display:inline-flex;align-items:center;gap:6px;background:rgba(255,255,255,.08);border:1px solid rgba(255,255,255,.18);border-radius:9999px;padding:5px 14px;font-size:9px;font-weight:700;color:rgba(255,255,255,.9);letter-spacing:.05em;">
          <span style="color:#53FE7A">●</span> VERTEX SACCO
        </div>
        <div class="coin-preview">
          <svg width="44" height="44" viewBox="0 0 100 100">
            <circle cx="50" cy="50" r="42" fill="#154F4B" stroke="#53FE7A" stroke-width="4"/>
            <text x="50" y="62" text-anchor="middle" fill="#53FE7A" font-size="34" font-weight="bold" font-family="sans-serif">V</text>
          </svg>
        </div>
        <div class="hero-t">VERTEX</div>
        <div class="hero-s">ቨርቴክስ ሳኮ · Smart Cooperative</div>
        <div class="chip-row">
          <div class="chip-g"><div class="ic">🏦</div><div class="lb">Savings<br>8.5%</div></div>
          <div class="chip-g"><div class="ic">⚡</div><div class="lb">Credit<br>3x</div></div>
          <div class="chip-g"><div class="ic">🏆</div><div class="lb">Dividend<br>12%</div></div>
        </div>
        <div class="btn-p">Start Joining Vertex SACCO →</div>
        <div class="btn-s">Member Sign In</div>
      </div>
    </div>
    <div style="text-align:center;margin-top:12px;font-size:11px;color:#52716E;font-weight:600;">390×780px · iPhone 16 Pro Style</div>
  </div>
  <div class="annotation-list">
    <div class="ann-item">
      <div class="ann-letter">A</div>
      <div>
        <div class="ann-title">Desktop Top Bar (hidden on mobile &lt;440px)</div>
        <div class="ann-desc">Shows "Vertex SACCO Live" badge with green pulse dot on the left. Right side shows "Staff Registration Desk →" link navigating to the member-staff registration portal (member-registration.html).</div>
      </div>
    </div>
    <div class="ann-item">
      <div class="ann-letter">B</div>
      <div>
        <div class="ann-title">iPhone 16 Pro Device Mockup Frame</div>
        <div class="ann-desc">Black matte bezel (10px border), 48px border-radius, Dynamic Island notch (100×24px pill), real-time status bar with live clock (updates every 10s via setInterval), WiFi, cellular, and battery icons.</div>
      </div>
    </div>
    <div class="ann-item">
      <div class="ann-letter">C</div>
      <div>
        <div class="ann-title">3D Spinning Vertex Coin (Interactive)</div>
        <div class="ann-desc">CSS 3D preserve-3d coin with front face (Vertex V logo), back face, 5 edge slices, emerald rim bevel, and ambient glow. Auto-spins on coinRealisticSpin @keyframe (8s loop). Click/tap calls flipCoin() — 720° flip over 900ms.</div>
      </div>
    </div>
    <div class="ann-item">
      <div class="ann-letter">D</div>
      <div>
        <div class="ann-title">Feature Trio Glassmorphism Chips</div>
        <div class="ann-desc">3-column grid with frosted-glass cards (backdrop-filter: blur(18px)). Each chip shows emoji icon + 2-line label (feature + rate). Hover: translateY(−2px) lift + slight opacity increase.</div>
      </div>
    </div>
    <div class="ann-item">
      <div class="ann-letter">E</div>
      <div>
        <div class="ann-title">Primary CTA: "Start Joining Vertex SACCO →"</div>
        <div class="ann-desc">54px height deep-teal liquid-glass pill. Calls openStepSheet('stepChannel') to begin the 7-step registration flow. Arrow icon in SVG animates right 3px on hover.</div>
      </div>
    </div>
    <div class="ann-item">
      <div class="ann-letter">F</div>
      <div>
        <div class="ann-title">Secondary CTA: "Member Sign In"</div>
        <div class="ann-desc">Pure white pill with teal text and deep shadow. Calls openMemberLoginSheet(). If localStorage has isRegistered=true, initLifecycle() auto-opens this login bypass at page load — skipping the hero entirely.</div>
      </div>
    </div>
  </div>
</div>
"""
    return write_html("PNG_01_Hero_Landing_Screen.html", "Hero Landing Screen", body, 1200)


def build_png_02_registration():
    body = """
<style>
  body { background:#E8EEEC;padding:40px;width:1200px; }
  .title-bar { display:flex;align-items:center;gap:14px;margin-bottom:28px; }
  .title-badge { background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;padding:6px 16px;border-radius:9999px;font-size:12px;font-weight:800;letter-spacing:.04em; }
  .main-title  { font-family:'Space Grotesk';font-size:28px;font-weight:800;color:#0A2624; }
  .steps-flow  { display:flex;gap:0;align-items:stretch;margin-bottom:28px; }
  .step-box { flex:1;background:#fff;border-radius:0;padding:18px 14px;text-align:center;position:relative;border:0.5px solid rgba(21,79,75,.12);box-shadow:0 2px 8px rgba(10,38,36,.04); }
  .step-box:first-child { border-radius:16px 0 0 16px; }
  .step-box:last-child  { border-radius:0 16px 16px 0; }
  .step-box-num { width:30px;height:30px;border-radius:50%;background:#154F4B;color:#fff;font-weight:800;font-size:13px;display:flex;align-items:center;justify-content:center;margin:0 auto 8px; }
  .step-box-title { font-weight:800;font-size:12px;color:#0A2624; }
  .step-box-sub   { font-size:10px;color:#52716E;margin-top:3px; }
  .step-arrow { width:16px;background:rgba(21,79,75,.08);display:flex;align-items:center;justify-content:center;font-size:14px;color:#154F4B;flex-shrink:0; }
  .details-grid { display:grid;grid-template-columns:1fr 1fr 1fr;gap:16px; }
  .detail-card { background:#fff;border-radius:16px;padding:18px;box-shadow:0 2px 10px rgba(10,38,36,.06);border:0.5px solid rgba(21,79,75,.1); }
  .dc-header { display:flex;align-items:center;gap:10px;margin-bottom:12px; }
  .dc-num { width:28px;height:28px;border-radius:50%;background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;font-weight:800;font-size:12px;display:flex;align-items:center;justify-content:center;flex-shrink:0; }
  .dc-title { font-weight:800;font-size:13px;color:#154F4B; }
  .field-row { display:flex;flex-direction:column;gap:7px;margin-bottom:8px; }
  .field-item { background:#F4F6F5;border-radius:10px;padding:9px 12px;font-size:11px; }
  .field-label { color:#52716E;font-size:10px;margin-bottom:2px; }
  .field-value { font-weight:700;color:#0A2624; }
  .tag { display:inline-block;padding:2px 8px;border-radius:9999px;font-size:10px;font-weight:700; }
  .tag-g { background:rgba(0,200,100,.12);color:#007D3E;border:0.5px solid rgba(0,200,100,.25); }
  .tag-t { background:rgba(21,79,75,.08);color:#154F4B;border:0.5px solid rgba(21,79,75,.2); }
  .otp-row { display:flex;gap:5px;justify-content:center;margin:10px 0; }
  .otp-cell { width:34px;height:40px;background:#fff;border:1.5px solid rgba(21,79,75,.18);border-radius:10px;display:flex;align-items:center;justify-content:center;font-weight:800;font-size:16px;color:#154F4B;font-family:'Space Grotesk'; }
  .otp-cell.active { border-color:#0D2E2B;box-shadow:0 0 0 3px rgba(21,79,75,.16); }
</style>

<div class="title-bar">
  <span class="title-badge">PROCESS 02</span>
  <div>
    <div class="main-title">Registration Flow — All 7 Steps</div>
    <div style="font-size:13px;color:#52716E;">Complete member onboarding from channel selection to CBS passbook issuance</div>
  </div>
</div>

<!-- FLOW BAR -->
<div style="display:flex;align-items:center;margin-bottom:24px;background:#fff;border-radius:16px;overflow:hidden;box-shadow:0 2px 12px rgba(10,38,36,.08);border:0.5px solid rgba(21,79,75,.1);">
  <div class="step-box"><div class="step-box-num">1</div><div class="step-box-title">Channel</div><div class="step-box-sub">Fayda / Phone</div></div>
  <div class="step-arrow">→</div>
  <div class="step-box"><div class="step-box-num">2</div><div class="step-box-title">Verify</div><div class="step-box-sub">OTP / NID</div></div>
  <div class="step-arrow">→</div>
  <div class="step-box"><div class="step-box-num">3</div><div class="step-box-title">Password</div><div class="step-box-sub">Set &amp; Confirm</div></div>
  <div class="step-arrow">→</div>
  <div class="step-box"><div class="step-box-num">4</div><div class="step-box-title">Personal</div><div class="step-box-sub">Name / DOB</div></div>
  <div class="step-arrow">→</div>
  <div class="step-box"><div class="step-box-num">5</div><div class="step-box-title">Address</div><div class="step-box-sub">City + Nominee</div></div>
  <div class="step-arrow">→</div>
  <div class="step-box"><div class="step-box-num">6</div><div class="step-box-title">Shares</div><div class="step-box-sub">Capital + Savings</div></div>
  <div class="step-arrow">→</div>
  <div class="step-box" style="border-radius:0 16px 16px 0;background:rgba(0,200,100,.06);"><div class="step-box-num" style="background:#007D3E;">7</div><div class="step-box-title">Authorize</div><div class="step-box-sub">Sign → Passbook</div></div>
</div>

<!-- DETAIL CARDS (steps 1-3) -->
<div class="details-grid" style="margin-bottom:16px;">
  <div class="detail-card">
    <div class="dc-header"><div class="dc-num">1</div><div class="dc-title">Channel Selection</div></div>
    <div style="font-size:11px;color:#52716E;margin-bottom:10px;">Two identity verification options presented as tappable selection cards.</div>
    <div class="field-row">
      <div class="field-item" style="border:1.5px solid #0D2E2B;background:rgba(0,200,100,.06);">
        <div style="display:flex;align-items:center;gap:8px;">
          <div style="width:38px;height:38px;border-radius:10px;background:linear-gradient(135deg,#0A2624,#0D2E2B);color:#fff;display:flex;align-items:center;justify-content:center;font-size:16px;flex-shrink:0;">🪪</div>
          <div>
            <div style="font-weight:800;font-size:12px;color:#0A2624;">Fayda National ID</div>
            <div style="font-size:10px;color:#52716E;">Auto-fills name, gender, DOB</div>
          </div>
        </div>
      </div>
      <div class="field-item">
        <div style="display:flex;align-items:center;gap:8px;">
          <div style="width:38px;height:38px;border-radius:10px;background:rgba(21,79,75,.08);color:#154F4B;display:flex;align-items:center;justify-content:center;font-size:16px;flex-shrink:0;">📱</div>
          <div>
            <div style="font-weight:800;font-size:12px;color:#0A2624;">Phone Number OTP</div>
            <div style="font-size:10px;color:#52716E;">Manual name entry in Step 4</div>
          </div>
        </div>
      </div>
    </div>
    <div style="font-size:10px;color:#52716E;"><b>Function:</b> selectChannel(type)</div>
  </div>

  <div class="detail-card">
    <div class="dc-header"><div class="dc-num">2</div><div class="dc-title">OTP Verification</div></div>
    <div style="font-size:11px;color:#52716E;margin-bottom:10px;">6-cell OTP input. Auto-advances on digit. Backspace returns. Paste distributes digits.</div>
    <div class="otp-row">
      <div class="otp-cell">•</div>
      <div class="otp-cell">•</div>
      <div class="otp-cell active">_</div>
      <div class="otp-cell"></div>
      <div class="otp-cell"></div>
      <div class="otp-cell"></div>
    </div>
    <div style="font-size:10px;color:#52716E;text-align:center;margin-bottom:10px;">44×52px cells · 14px border-radius · teal focus ring</div>
    <div class="field-item"><div class="field-label">Fayda path → verifyFaydaOtp()</div><div class="field-value">Auto-fills: Name, Gender, DOB</div></div>
    <div class="field-item" style="margin-top:7px;"><div class="field-label">Phone path → verifyPhoneOtp()</div><div class="field-value">Saves phone, manual name in Step 4</div></div>
  </div>

  <div class="detail-card">
    <div class="dc-header"><div class="dc-num">3</div><div class="dc-title">Password Creation</div></div>
    <div style="font-size:11px;color:#52716E;margin-bottom:10px;">Member sets account password. Min 6 characters. Confirm must match.</div>
    <div class="field-row">
      <div class="field-item">
        <div class="field-label">New Password (min 6 chars)</div>
        <div style="display:flex;justify-content:space-between;align-items:center;">
          <span style="color:#0A2624;font-weight:700;">••••••••</span>
          <span style="font-size:10px;color:#52716E;">👁</span>
        </div>
      </div>
      <div class="field-item">
        <div class="field-label">Confirm Password (must match)</div>
        <div style="display:flex;justify-content:space-between;align-items:center;">
          <span style="color:#0A2624;font-weight:700;">••••••••</span>
          <span style="font-size:10px;color:#52716E;">👁</span>
        </div>
      </div>
    </div>
    <div style="font-size:10px;color:#52716E;"><b>Function:</b> savePasswordStep() → stores password in appState.member · opens stepPersonal</div>
  </div>
</div>

<!-- DETAIL CARDS (steps 4-7) -->
<div class="details-grid">
  <div class="detail-card">
    <div class="dc-header"><div class="dc-num">4</div><div class="dc-title">Personal Information</div></div>
    <div class="field-row">
      <div class="field-item">
        <div class="field-label">Full Name (Fayda: locked read-only ✓)</div>
        <div class="field-value" style="color:#154F4B;">Selam Tesfaye Kebede</div>
      </div>
      <div class="field-item">
        <div class="field-label">Gender (select dropdown)</div>
        <div class="field-value">Female</div>
      </div>
      <div class="field-item">
        <div class="field-label">Date of Birth (date picker)</div>
        <div class="field-value">1994-03-15</div>
      </div>
      <div class="field-item">
        <div class="field-label">Occupation (always manual)</div>
        <div class="field-value">Teacher</div>
      </div>
    </div>
    <div style="font-size:10px;color:#52716E;"><b>Function:</b> savePersonalStep() → opens stepAddress</div>
  </div>

  <div class="detail-card">
    <div class="dc-header"><div class="dc-num">5</div><div class="dc-title">Address &amp; Nominee</div></div>
    <div class="field-row">
      <div style="display:grid;grid-template-columns:1fr 1fr 1fr;gap:5px;">
        <div style="background:#154F4B;color:#fff;border-radius:8px;padding:6px;text-align:center;font-size:10px;font-weight:700;">Addis Ababa ✓</div>
        <div style="background:#F4F6F5;border-radius:8px;padding:6px;text-align:center;font-size:10px;font-weight:700;color:#0A2624;">Dire Dawa</div>
        <div style="background:#F4F6F5;border-radius:8px;padding:6px;text-align:center;font-size:10px;font-weight:700;color:#0A2624;">Bahir Dar</div>
        <div style="background:#F4F6F5;border-radius:8px;padding:6px;text-align:center;font-size:10px;font-weight:700;color:#0A2624;">Hawassa</div>
        <div style="background:#F4F6F5;border-radius:8px;padding:6px;text-align:center;font-size:10px;font-weight:700;color:#0A2624;">Mekelle</div>
        <div style="background:#F4F6F5;border-radius:8px;padding:6px;text-align:center;font-size:10px;font-weight:700;color:#0A2624;">Adama</div>
      </div>
      <div class="field-item"><div class="field-label">Sub-city / Woreda (required)</div><div class="field-value">Bole</div></div>
      <div class="field-item"><div class="field-label">Nominee Name (required)</div><div class="field-value">Dawit Tesfaye</div></div>
      <div class="field-item"><div class="field-label">Relationship · Phone</div><div class="field-value">Spouse · 0911 XXX XXX</div></div>
    </div>
    <div style="font-size:10px;color:#52716E;"><b>Function:</b> saveAddressStep() → calcCBS() → opens stepShares</div>
  </div>

  <div class="detail-card">
    <div class="dc-header"><div class="dc-num">6–7</div><div class="dc-title">Shares, Savings &amp; Final Auth</div></div>
    <div style="display:flex;align-items:center;justify-content:space-between;background:#fff;border:1.5px solid rgba(21,79,75,.14);border-radius:12px;padding:9px 12px;margin-bottom:8px;">
      <div style="width:30px;height:30px;border-radius:50%;background:rgba(21,79,75,.08);display:flex;align-items:center;justify-content:center;font-weight:800;color:#154F4B;">−</div>
      <div style="text-align:center;">
        <div style="font-family:'Space Grotesk';font-size:20px;font-weight:800;color:#154F4B;">1</div>
        <div style="font-size:9px;color:#52716E;">shares × ETB 1,000</div>
      </div>
      <div style="width:30px;height:30px;border-radius:50%;background:rgba(21,79,75,.08);display:flex;align-items:center;justify-content:center;font-weight:800;color:#154F4B;">+</div>
    </div>
    <div style="background:#F4F6F5;border-radius:12px;padding:10px;margin-bottom:8px;">
      <div style="font-size:10px;font-weight:700;color:#154F4B;margin-bottom:6px;">CBS Cost Breakdown (live)</div>
      <div style="display:flex;justify-content:space-between;font-size:10.5px;margin-bottom:4px;"><span style="color:#52716E;">Share Capital:</span><b>ETB 1,000</b></div>
      <div style="display:flex;justify-content:space-between;font-size:10.5px;margin-bottom:4px;"><span style="color:#52716E;">Admission Fee:</span><b>ETB 200</b></div>
      <div style="display:flex;justify-content:space-between;font-size:10.5px;margin-bottom:8px;"><span style="color:#52716E;">Initial Savings:</span><b>ETB 1,000</b></div>
      <div style="display:flex;justify-content:space-between;border-top:1px dashed rgba(21,79,75,.2);padding-top:8px;">
        <span style="font-weight:800;font-size:11px;color:#154F4B;">TOTAL:</span>
        <span style="font-family:'Space Grotesk';font-size:16px;font-weight:900;color:#154F4B;">ETB 2,200</span>
      </div>
    </div>
    <div style="background:rgba(0,200,100,.06);border:1px solid rgba(0,200,100,.2);border-radius:10px;padding:9px;font-size:10.5px;">
      <b>Step 7 — submitFinalRegistration():</b> Generates VTX-M-2026-XXXX · Sets isRegistered=true · Saves to localStorage · Creates 3 initial transactions · Opens Digital Passbook
    </div>
  </div>
</div>
"""
    return write_html("PNG_02_Registration_Flow.html", "Registration Flow", body, 1200)


def build_png_03_dashboard():
    body = """
<style>
  body { background:#E8EEEC;padding:40px;width:1200px; }
  .title-bar { display:flex;align-items:center;gap:14px;margin-bottom:28px; }
  .title-badge { background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;padding:6px 16px;border-radius:9999px;font-size:12px;font-weight:800;letter-spacing:.04em; }
  .main-title  { font-family:'Space Grotesk';font-size:28px;font-weight:800;color:#0A2624; }
  .dash-frame  { width:280px;min-height:560px;background:#F4F6F5;border:8px solid #16181B;border-radius:40px;overflow:hidden;box-shadow:0 24px 60px rgba(0,0,0,.4); }
  .dash-header { background:linear-gradient(135deg,#0A2624,#154F4B);padding:14px 16px 12px;color:#fff; }
  .dash-tabs   { display:flex;background:#fff;border-top:1px solid rgba(21,79,75,.08);padding:8px 4px 4px; }
  .dash-tab    { flex:1;text-align:center;font-size:9px;font-weight:700;color:#52716E;padding:6px 2px; }
  .dash-tab.active { color:#154F4B; }
  .hero-card   { background:linear-gradient(135deg,#0A2624,#154F4B);border-radius:18px;padding:14px;margin:12px;color:#fff; }
  .service-grid { display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin:0 12px 10px; }
  .svc-item    { background:#fff;border-radius:12px;padding:10px;text-align:center;box-shadow:0 2px 8px rgba(10,38,36,.06); }
  .svc-icon    { width:34px;height:34px;border-radius:10px;background:#EBF4F2;color:#154F4B;display:flex;align-items:center;justify-content:center;margin:0 auto 5px;font-size:14px; }
</style>

<div class="title-bar">
  <span class="title-badge">SCREEN 03</span>
  <div>
    <div class="main-title">Dashboard — 4 Navigation Tabs</div>
    <div style="font-size:13px;color:#52716E;">Home · Accounts · Loans &amp; Credit · Profile &amp; Settings</div>
  </div>
</div>

<div style="display:flex;gap:24px;align-items:flex-start;">

  <!-- Phone mockup -->
  <div style="flex-shrink:0;">
    <div class="dash-frame">
      <div class="dash-header">
        <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:10px;">
          <div>
            <div style="font-size:9px;color:rgba(255,255,255,.7);">Good afternoon 👋</div>
            <div style="font-family:'Space Grotesk';font-size:16px;font-weight:800;">Selam Tesfaye</div>
          </div>
          <div style="display:flex;gap:8px;">
            <div style="width:30px;height:30px;border-radius:50%;background:rgba(255,255,255,.12);display:flex;align-items:center;justify-content:center;font-size:12px;">🔔</div>
            <div style="width:30px;height:30px;border-radius:50%;background:#53FE7A;color:#0A2624;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:800;">S</div>
          </div>
        </div>
      </div>

      <!-- Balance card -->
      <div class="hero-card">
        <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:10px;">
          <div style="font-size:9px;color:rgba(255,255,255,.7);">SAVINGS BALANCE</div>
          <div style="display:flex;gap:8px;">
            <span style="font-size:9px;background:rgba(255,255,255,.12);padding:2px 8px;border-radius:9999px;cursor:pointer;">Savings</span>
            <span style="font-size:9px;background:rgba(255,255,255,.08);padding:2px 8px;border-radius:9999px;cursor:pointer;color:rgba(255,255,255,.65);">Shares</span>
          </div>
        </div>
        <div style="font-family:'Space Grotesk';font-size:26px;font-weight:800;color:#53FE7A;">ETB 1,000.00</div>
        <div style="font-size:9px;color:rgba(255,255,255,.7);margin-top:4px;">Active Member · 8.5% p.a.</div>
      </div>

      <!-- Services -->
      <div class="service-grid">
        <div class="svc-item"><div class="svc-icon">＋</div><div style="font-size:9px;font-weight:800;color:#154F4B;">Deposit</div><div style="font-size:8px;color:#007D3E;">0% Fee</div></div>
        <div class="svc-item"><div class="svc-icon">⚡</div><div style="font-size:9px;font-weight:800;color:#154F4B;">Credit</div><div style="font-size:8px;color:#007D3E;">30 Sec</div></div>
        <div class="svc-item"><div class="svc-icon">💳</div><div style="font-size:9px;font-weight:800;color:#154F4B;">Loans</div><div style="font-size:8px;color:#007D3E;">8 Types</div></div>
        <div class="svc-item"><div class="svc-icon">🎁</div><div style="font-size:9px;font-weight:800;color:#154F4B;">Win &amp; Earn</div><div style="font-size:8px;color:#007D3E;">ETB 500+</div></div>
        <div class="svc-item"><div class="svc-icon">📊</div><div style="font-size:9px;font-weight:800;color:#154F4B;">Dividends</div><div style="font-size:8px;color:#007D3E;">12% Yield</div></div>
        <div class="svc-item"><div class="svc-icon">🏦</div><div style="font-size:9px;font-weight:800;color:#154F4B;">Savings</div><div style="font-size:8px;color:#007D3E;">3 Plans</div></div>
      </div>

      <!-- Activity -->
      <div style="margin:0 12px;font-size:10px;font-weight:800;color:#0A2624;margin-bottom:6px;">Recent Activity</div>
      <div style="margin:0 12px;display:flex;flex-direction:column;gap:5px;">
        <div style="background:#fff;border-radius:9px;padding:7px 10px;display:flex;justify-content:space-between;font-size:9px;"><span style="font-weight:700;color:#0A2624;">Savings Deposit</span><span style="color:#007D3E;font-weight:800;">+ETB 1,000</span></div>
        <div style="background:#fff;border-radius:9px;padding:7px 10px;display:flex;justify-content:space-between;font-size:9px;"><span style="font-weight:700;color:#0A2624;">Share Capital</span><span style="color:#C0392B;font-weight:800;">−ETB 1,000</span></div>
      </div>

      <!-- Bottom nav -->
      <div class="dash-tabs" style="margin-top:16px;">
        <div class="dash-tab active">🏠<br>Home</div>
        <div class="dash-tab">💳<br>Accounts</div>
        <div class="dash-tab">⚡<br>Loans</div>
        <div class="dash-tab">👤<br>Profile</div>
      </div>
    </div>
  </div>

  <!-- Tab descriptions -->
  <div style="flex:1;display:flex;flex-direction:column;gap:14px;">

    <div style="background:#fff;border-radius:16px;padding:18px;box-shadow:0 2px 10px rgba(10,38,36,.06);border:0.5px solid rgba(21,79,75,.1);">
      <div style="display:flex;align-items:center;gap:10px;margin-bottom:10px;">
        <div style="width:36px;height:36px;border-radius:12px;background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;display:flex;align-items:center;justify-content:center;font-size:16px;">🏠</div>
        <div>
          <div style="font-weight:800;font-size:14px;color:#0A2624;">Tab 1 — Home</div>
          <div style="font-size:11px;color:#52716E;">switchDashTab('home')</div>
        </div>
      </div>
      <ul style="font-size:11.5px;color:#52716E;line-height:1.9;padding-left:16px;">
        <li>Hero balance card with Savings/Shares switcher + privacy toggle (eye icon)</li>
        <li>Ad campaign carousel (3 slides, 4s auto-scroll) — links to Deposit/Loan modals</li>
        <li>6 Core Service tile grid — Deposit, Instant Credit, Loans, Win &amp; Earn, Dividends, Savings</li>
        <li>Pre-approved 3x Credit capacity widget with live gauge progress bar</li>
        <li>Filterable recent transactions feed (All / Savings / Shares / Loans chips)</li>
      </ul>
    </div>

    <div style="background:#fff;border-radius:16px;padding:18px;box-shadow:0 2px 10px rgba(10,38,36,.06);border:0.5px solid rgba(21,79,75,.1);">
      <div style="display:flex;align-items:center;gap:10px;margin-bottom:10px;">
        <div style="width:36px;height:36px;border-radius:12px;background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;display:flex;align-items:center;justify-content:center;font-size:16px;">💳</div>
        <div>
          <div style="font-weight:800;font-size:14px;color:#0A2624;">Tab 2 — Accounts</div>
          <div style="font-size:11px;color:#52716E;">switchDashTab('accounts')</div>
        </div>
      </div>
      <ul style="font-size:11.5px;color:#52716E;line-height:1.9;padding-left:16px;">
        <li>Monthly Savings card — 8.5% p.a., balance, monthly pledge, deposit button</li>
        <li>Share Capital card — 12% dividend, share count, estimated ETB 120/year payout</li>
        <li>Emergency Fund card — voluntary, instant withdrawable, ETB 0.00 starting balance</li>
      </ul>
    </div>

    <div style="background:#fff;border-radius:16px;padding:18px;box-shadow:0 2px 10px rgba(10,38,36,.06);border:0.5px solid rgba(21,79,75,.1);">
      <div style="display:flex;align-items:center;gap:10px;margin-bottom:10px;">
        <div style="width:36px;height:36px;border-radius:12px;background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;display:flex;align-items:center;justify-content:center;font-size:16px;">⚡</div>
        <div>
          <div style="font-weight:800;font-size:14px;color:#0A2624;">Tab 3 — Loans &amp; Credit</div>
          <div style="font-size:11px;color:#52716E;">switchDashTab('loans')</div>
        </div>
      </div>
      <ul style="font-size:11.5px;color:#52716E;line-height:1.9;padding-left:16px;">
        <li>Borrowing limit card — ETB 3,000 pre-approved, 3.0x multiplier, 9.5% p.a. fixed rate</li>
        <li>Active loans status — "No Active Loans" / or repayment schedule</li>
        <li>Cooperative Loan Catalog — 8 types with rates (Emergency 9.5%, Education 9.0%, Personal Dev 10.5%, etc.)</li>
      </ul>
    </div>

    <div style="background:#fff;border-radius:16px;padding:18px;box-shadow:0 2px 10px rgba(10,38,36,.06);border:0.5px solid rgba(21,79,75,.1);">
      <div style="display:flex;align-items:center;gap:10px;margin-bottom:10px;">
        <div style="width:36px;height:36px;border-radius:12px;background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;display:flex;align-items:center;justify-content:center;font-size:16px;">👤</div>
        <div>
          <div style="font-weight:800;font-size:14px;color:#0A2624;">Tab 4 — Profile &amp; Settings</div>
          <div style="font-size:11px;color:#52716E;">switchDashTab('profile') → 4 sub-tabs</div>
        </div>
      </div>
      <ul style="font-size:11.5px;color:#52716E;line-height:1.9;padding-left:16px;">
        <li><b>Profile:</b> Avatar initial, member ID, Fayda badge, nominee, branch, CBS status, E-Passbook button, Lock Session</li>
        <li><b>Ranking:</b> Level 4 Emerald · 2850/3500 XP · circular gauge · 6-month savings streak chart · Top 2% · Credit 98/100</li>
        <li><b>Settings:</b> Light/Dark theme toggle · Language (English / አማርኛ / Oromoo) · Notifications / Biometrics toggles</li>
        <li><b>About:</b> 5 GPS branch map · Bole, Kazanchis, Piassa, Mexico, Megenagna — click opens Google Maps</li>
      </ul>
    </div>
  </div>
</div>
"""
    return write_html("PNG_03_Dashboard_Tabs.html", "Dashboard Navigation Tabs", body, 1200)


def build_png_04_modals():
    body = """
<style>
  body { background:#E8EEEC;padding:40px;width:1200px; }
  .title-bar { display:flex;align-items:center;gap:14px;margin-bottom:28px; }
  .title-badge { background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;padding:6px 16px;border-radius:9999px;font-size:12px;font-weight:800;letter-spacing:.04em; }
  .main-title  { font-family:'Space Grotesk';font-size:28px;font-weight:800;color:#0A2624; }
  .modal-grid  { display:grid;grid-template-columns:repeat(3,1fr);gap:16px; }
  .modal-card  { background:#fff;border-radius:16px;padding:16px;box-shadow:0 2px 10px rgba(10,38,36,.06);border:0.5px solid rgba(21,79,75,.1); }
  .mc-header   { display:flex;align-items:center;gap:10px;margin-bottom:10px; }
  .mc-icon     { width:40px;height:40px;border-radius:12px;background:linear-gradient(135deg,#154F4B,#0A2624);color:#53FE7A;display:flex;align-items:center;justify-content:center;font-size:18px;flex-shrink:0; }
  .mc-num      { font-size:10px;font-weight:800;color:#52716E;text-transform:uppercase;letter-spacing:.04em; }
  .mc-title    { font-weight:800;font-size:13px;color:#0A2624; }
  .mc-desc     { font-size:11px;color:#52716E;line-height:1.6; }
  .mc-trigger  { margin-top:8px;font-size:10px;color:#154F4B;font-weight:700;background:rgba(21,79,75,.06);padding:4px 10px;border-radius:9999px;display:inline-block; }
  .mc-badge    { margin-top:6px;font-size:10px;font-weight:700;color:#007D3E;background:rgba(0,200,100,.1);padding:2px 8px;border-radius:9999px;display:inline-block; }
</style>

<div class="title-bar">
  <span class="title-badge">MODALS 09</span>
  <div>
    <div class="main-title">All 12 Service Modals &amp; Bottom-Sheet Drawers</div>
    <div style="font-size:13px;color:#52716E;">Each modal is a bottom-sheet drawer with handle, title bar, content, and action button</div>
  </div>
</div>

<div class="modal-grid">

  <div class="modal-card">
    <div class="mc-header">
      <div class="mc-icon">＋</div>
      <div>
        <div class="mc-num">Modal 1</div>
        <div class="mc-title">Deposit</div>
      </div>
    </div>
    <div class="mc-desc">Select target account (Savings / Shares). Enter amount. Choose payment method (Telebirr, CBE Birr, M-PESA, Amole, Bank Transfer). Premium dark-teal payment card shows rate badge. Confirm triggers Transaction Receipt modal.</div>
    <div class="mc-trigger">openDepositModal(target)</div>
    <div class="mc-badge">0% processing fee</div>
  </div>

  <div class="modal-card">
    <div class="mc-header">
      <div class="mc-icon">⚡</div>
      <div>
        <div class="mc-num">Modal 2</div>
        <div class="mc-title">Instant Credit Calculator</div>
      </div>
    </div>
    <div class="mc-desc">Pre-approved 3x borrowing limit display. Amount input or slider up to limit. Live calculation: monthly installment, interest total, repayment period selector. Apply button processes instantly. Rate: 9.5% p.a. fixed.</div>
    <div class="mc-trigger">openLoanModal()</div>
    <div class="mc-badge">30-second approval</div>
  </div>

  <div class="modal-card">
    <div class="mc-header">
      <div class="mc-icon">💳</div>
      <div>
        <div class="mc-num">Modal 3</div>
        <div class="mc-title">Loan Product Catalog</div>
      </div>
    </div>
    <div class="mc-desc">Full list of 8 cooperative loan types: Emergency Rapid (9.5%, 3mo), Personal Dev (10.5%, 6-24mo), Education (9.0%, 3-12mo, zero fee), Housing Improvement, Business Growth, Agriculture, Vehicle, Wedding. Tap any to open loan calculator.</div>
    <div class="mc-trigger">openLoanCatalogModal()</div>
    <div class="mc-badge">8 loan types available</div>
  </div>

  <div class="modal-card">
    <div class="mc-header">
      <div class="mc-icon">🎁</div>
      <div>
        <div class="mc-num">Modal 4</div>
        <div class="mc-title">Win &amp; Earn / Affiliate Rewards</div>
      </div>
    </div>
    <div class="mc-desc">Shows personal promo code (VTX-WIN8841) with copy + share buttons. Redeem field for friend's coupon. Referral feed showing friends who joined + rewards earned. Hero card: total earnings (ETB), referral count, conversion rate.</div>
    <div class="mc-trigger">openWinAndEarnModal()</div>
    <div class="mc-badge">ETB 100 reg + ETB 500 funding</div>
  </div>

  <div class="modal-card">
    <div class="mc-header">
      <div class="mc-icon">📊</div>
      <div>
        <div class="mc-num">Modal 5</div>
        <div class="mc-title">Share Dividend Calculator</div>
      </div>
    </div>
    <div class="mc-desc">Shows SACCO Board–declared 12.0% annual dividend for 2026. Displays owned shares and estimated yearly payout (ETB 120/share). "Buy More Shares → Increase Dividend" action links to Share Deposit modal.</div>
    <div class="mc-trigger">openDividendModal()</div>
    <div class="mc-badge">12.0% p.a. annual yield</div>
  </div>

  <div class="modal-card">
    <div class="mc-header">
      <div class="mc-icon">🏦</div>
      <div>
        <div class="mc-num">Modal 6</div>
        <div class="mc-title">Savings Account Plans</div>
      </div>
    </div>
    <div class="mc-desc">Three savings plan cards: (1) Member Regular Savings 8.5% — compulsory monthly pledge with guaranteed yield; (2) Kids Future Savings 9.5% — for children education fund; (3) Voluntary Flexible 7.5% — instant withdrawable, no commitment.</div>
    <div class="mc-trigger">openSavingsAccountsModal()</div>
    <div class="mc-badge">3 savings plan options</div>
  </div>

  <div class="modal-card">
    <div class="mc-header">
      <div class="mc-icon">📒</div>
      <div>
        <div class="mc-num">Modal 7</div>
        <div class="mc-title">Digital E-Passbook</div>
      </div>
    </div>
    <div class="mc-desc">Official CBS passbook view. Shows member identity, member number, branch assignment (Bole Main Desk #04), all account types with balances, complete transaction history with IDs, timestamps, payment channels, and reference codes.</div>
    <div class="mc-trigger">openPassbookModal()</div>
    <div class="mc-badge">Full CBS transaction history</div>
  </div>

  <div class="modal-card">
    <div class="mc-header">
      <div class="mc-icon">🤝</div>
      <div>
        <div class="mc-num">Modal 8</div>
        <div class="mc-title">Peer Guarantor Invite</div>
      </div>
    </div>
    <div class="mc-desc">Required for some loan applications. Shows guarantor card with invite code. "Invite / Request Peer Guarantor" button copies code to clipboard and shows toast confirmation. Used for loans requiring a co-signatory per SACCO bylaws.</div>
    <div class="mc-trigger">openGuarantorModal()</div>
    <div class="mc-badge">Peer-to-peer loan guarantee</div>
  </div>

  <div class="modal-card">
    <div class="mc-header">
      <div class="mc-icon">🏢</div>
      <div>
        <div class="mc-num">Modal 9</div>
        <div class="mc-title">Branch Liaison Desk</div>
      </div>
    </div>
    <div class="mc-desc">Assigned branch contact info: Bole Main Branch · Desk #04. Officer: Marta Haile (Senior MRO). Phone: +251 11 662 9000 / 8820 Toll-Free. Hours: Mon–Sat 8:00 AM – 5:30 PM EAT. "Call Branch Officer" action button for immediate connection.</div>
    <div class="mc-trigger">openDeskModal()</div>
    <div class="mc-badge">In-person &amp; phone support</div>
  </div>

  <div class="modal-card">
    <div class="mc-header">
      <div class="mc-icon">🧾</div>
      <div>
        <div class="mc-num">Modal 10</div>
        <div class="mc-title">Transaction Receipt</div>
      </div>
    </div>
    <div class="mc-desc">Auto-opens after any deposit or payment. Shows: amount with + indicator, title, Transaction ID (TXN-XXXX), payment channel (Telebirr SuperApp), reference code (TB-XXXXXXXX), timestamp, and core banking ledger account. Download/Share action.</div>
    <div class="mc-trigger">openTxReceipt(txObj)</div>
    <div class="mc-badge">Auto-triggered post-payment</div>
  </div>

  <div class="modal-card">
    <div class="mc-header">
      <div class="mc-icon">🔔</div>
      <div>
        <div class="mc-num">Modal 11</div>
        <div class="mc-title">Notifications &amp; Announcements</div>
      </div>
    </div>
    <div class="mc-desc">Notification center drawer with 3 cards: (1) 12% Dividend Declared — links to Dividend modal; (2) 3x Credit Pre-Approved — links to Loan modal; (3) Welcome to SACCO — links to Passbook. Tapping card opens detail popout with full body, metadata, and action CTA.</div>
    <div class="mc-trigger">openNotifDrawer()</div>
    <div class="mc-badge">3 actionable notification types</div>
  </div>

  <div class="modal-card" style="border-color:rgba(83,254,122,.3);background:linear-gradient(135deg,rgba(236,251,245,.6),#fff);">
    <div class="mc-header">
      <div class="mc-icon" style="background:linear-gradient(135deg,#0A2624,#154F4B);color:#53FE7A;">🤖</div>
      <div>
        <div class="mc-num">Modal 12</div>
        <div class="mc-title">Vertex Intelligence AI Chat</div>
      </div>
    </div>
    <div class="mc-desc">AI assistant with animated bot character (blinking eyes 3.8s, floating 3.2s, antenna jewel glow). Quick-prompt chips (Loan Limit, Savings 8.5%, Win ETB 500, Dividends 12%). Chat thread. 450ms typing indicator. 6-topic keyword response engine with action buttons.</div>
    <div class="mc-trigger">openAiAssistantModal() — FAB button</div>
    <div class="mc-badge" style="background:rgba(83,254,122,.15);color:#0A2624;border:0.5px solid rgba(83,254,122,.4);">Smart keyword-matched responses</div>
  </div>

</div>
"""
    return write_html("PNG_04_Service_Modals.html", "Service Modals Overview", body, 1200)


def build_png_05_ai():
    body = """
<style>
  body { background:#E8EEEC;padding:40px;width:1200px; }
  .title-bar { display:flex;align-items:center;gap:14px;margin-bottom:28px; }
  .title-badge { background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;padding:6px 16px;border-radius:9999px;font-size:12px;font-weight:800;letter-spacing:.04em; }
  .main-title  { font-family:'Space Grotesk';font-size:28px;font-weight:800;color:#0A2624; }
  .grid-2 { display:grid;grid-template-columns:1fr 1fr;gap:20px; }
  .card { background:#fff;border-radius:16px;padding:18px;box-shadow:0 2px 10px rgba(10,38,36,.06);border:0.5px solid rgba(21,79,75,.1); }
  .ai-card-dark { background:linear-gradient(135deg,rgba(236,251,245,.85),#fff);border-color:rgba(83,254,122,.4); }
  .ai-bot-preview { width:60px;height:60px;position:relative;margin:0 auto 8px; }
  .msg-bubble-bot { background:rgba(246,250,248,.96);border:0.5px solid rgba(21,79,75,.12);border-radius:18px;border-bottom-left-radius:4px;padding:11px 14px;font-size:12px;line-height:1.5;max-width:85%;margin-bottom:8px; }
  .msg-bubble-user { background:linear-gradient(135deg,#154F4B,#072320);color:#fff;border-radius:18px;border-bottom-right-radius:4px;padding:11px 14px;font-size:12px;line-height:1.5;max-width:85%;margin-left:auto;margin-bottom:8px; }
  .chip-pill { display:inline-flex;align-items:center;gap:6px;background:#fff;border:1px solid rgba(21,79,75,.13);border-radius:9999px;padding:6px 12px;font-size:11px;font-weight:700;color:#072320;margin:3px; }
  .chip-icon { width:18px;height:18px;border-radius:50%;background:rgba(83,254,122,.18);display:inline-flex;align-items:center;justify-content:center;color:#00C864;font-size:9px; }
</style>

<div class="title-bar">
  <span class="title-badge">FEATURE 10</span>
  <div>
    <div class="main-title">Vertex Intelligence — AI Chat Assistant</div>
    <div style="font-size:13px;color:#52716E;">Apple Siri Pro aesthetic · Animated bot character · Smart keyword responses · 6 response categories</div>
  </div>
</div>

<div class="grid-2">
  <div class="card ai-card-dark">
    <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:14px;">🤖 AI Bot Character &amp; Animations</div>
    <div style="display:flex;gap:16px;align-items:flex-start;">
      <div style="text-align:center;flex-shrink:0;">
        <div style="width:80px;height:80px;background:linear-gradient(135deg,#E8F9F3,#fff);border:1px solid rgba(83,254,122,.4);border-radius:20px;display:flex;align-items:center;justify-content:center;margin-bottom:8px;box-shadow:0 0 16px rgba(83,254,122,.12);">
          <svg width="58" height="58" viewBox="0 0 100 100">
            <line x1="50" y1="18" x2="50" y2="8" stroke="#53FE7A" stroke-width="3" stroke-linecap="round"/>
            <circle cx="50" cy="7" r="4.5" fill="#53FE7A"/>
            <rect x="18" y="18" width="64" height="56" rx="22" fill="#E8F9F3" stroke="#53FE7A" stroke-width="2.2"/>
            <rect x="26" y="28" width="48" height="34" rx="14" fill="#072320"/>
            <ellipse cx="39" cy="42" rx="4.5" ry="6" fill="#53FE7A"/>
            <ellipse cx="61" cy="42" rx="4.5" ry="6" fill="#53FE7A"/>
            <circle cx="41" cy="40.5" r="1.5" fill="#fff"/>
            <circle cx="63" cy="40.5" r="1.5" fill="#fff"/>
            <path d="M43 51 Q50 56 57 51" fill="none" stroke="#53FE7A" stroke-width="2.2" stroke-linecap="round"/>
            <rect x="12" y="38" width="6" height="14" rx="3" fill="#154F4B" stroke="#53FE7A" stroke-width="1.5"/>
            <rect x="82" y="38" width="6" height="14" rx="3" fill="#154F4B" stroke="#53FE7A" stroke-width="1.5"/>
          </svg>
        </div>
        <div style="font-size:9px;font-weight:700;color:#52716E;text-align:center;">Hi Selam ✦</div>
        <div style="font-size:8px;color:#4D6B67;text-align:center;">Smart Financial Concierge</div>
      </div>
      <div style="flex:1;">
        <table style="width:100%;font-size:11px;border-collapse:collapse;">
          <tr><th style="text-align:left;padding:5px 8px;background:rgba(21,79,75,.06);font-size:10px;font-weight:800;color:#154F4B;text-transform:uppercase;">Element</th><th style="text-align:left;padding:5px 8px;background:rgba(21,79,75,.06);font-size:10px;font-weight:800;color:#154F4B;text-transform:uppercase;">Animation</th></tr>
          <tr><td style="padding:6px 8px;border-bottom:0.5px solid rgba(21,79,75,.06);font-weight:700;">Bot floating</td><td style="padding:6px 8px;border-bottom:0.5px solid rgba(21,79,75,.06);color:#52716E;">botFloat 3.2s up-down ease-in-out</td></tr>
          <tr><td style="padding:6px 8px;border-bottom:0.5px solid rgba(21,79,75,.06);font-weight:700;">Eye blink</td><td style="padding:6px 8px;border-bottom:0.5px solid rgba(21,79,75,.06);color:#52716E;">botEyeBlink 3.8s — scaleY(0.1) at 96%</td></tr>
          <tr><td style="padding:6px 8px;border-bottom:0.5px solid rgba(21,79,75,.06);font-weight:700;">Antenna jewel</td><td style="padding:6px 8px;border-bottom:0.5px solid rgba(21,79,75,.06);color:#52716E;">jewelGlow 2.4s mint drop-shadow pulse</td></tr>
          <tr><td style="padding:6px 8px;border-bottom:0.5px solid rgba(21,79,75,.06);font-weight:700;">Aura ring</td><td style="padding:6px 8px;border-bottom:0.5px solid rgba(21,79,75,.06);color:#52716E;">botAuraPulse 3s scale 0.9→1.15</td></tr>
          <tr><td style="padding:6px 8px;font-weight:700;">Sparkle ✦</td><td style="padding:6px 8px;color:#52716E;">aiSparkleSpin 4s rotate 180° at 50%</td></tr>
        </table>
      </div>
    </div>
  </div>

  <div class="card">
    <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:12px;">💬 Chat Thread — Message Styles</div>
    <div class="msg-bubble-bot">
      You have <strong>ETB 1,000.00</strong> active savings.
      <div style="display:inline-flex;align-items:center;gap:5px;background:rgba(83,254,122,.15);border:0.5px solid rgba(83,254,122,.35);color:#072320;padding:3px 8px;border-radius:9999px;font-size:10.5px;font-weight:700;margin-top:5px;">⚡ Pre-Approved: <strong>ETB 3,000.00</strong></div>
      <div style="font-size:9px;color:#7A918E;margin-top:4px;">Just now · Bot</div>
    </div>
    <div class="msg-bubble-user">
      Check my loan limit
      <div style="font-size:9px;color:rgba(255,255,255,.65);margin-top:4px;text-align:right;">Just now</div>
    </div>
    <div class="msg-bubble-bot">
      Based on your savings of <b>ETB 1,000</b>, your <b>3X credit limit is ETB 3,000</b> at <b>9.5% p.a.</b> fixed!
      <div style="margin-top:8px;background:linear-gradient(135deg,#154F4B,#0A2624);color:#fff;border-radius:9999px;padding:6px 12px;font-size:11px;font-weight:700;display:inline-block;">Explore 8 Loan Types →</div>
    </div>
    <div style="display:flex;align-items:center;gap:5px;padding:10px 14px;background:rgba(246,250,248,.96);border:0.5px solid rgba(21,79,75,.12);border-radius:18px;border-bottom-left-radius:4px;width:fit-content;">
      <div style="width:5px;height:5px;border-radius:50%;background:#00C864;animation:bounce .6s infinite;"></div>
      <div style="width:5px;height:5px;border-radius:50%;background:#00C864;animation:bounce .6s .2s infinite;"></div>
      <div style="width:5px;height:5px;border-radius:50%;background:#00C864;animation:bounce .6s .4s infinite;"></div>
      <span style="font-size:10px;color:#52716E;margin-left:4px;">Typing...</span>
    </div>
  </div>

  <div class="card">
    <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:12px;">⚡ Quick Prompt Chips (Scrollable)</div>
    <div style="margin-bottom:12px;">
      <div class="chip-pill"><span class="chip-icon">⚡</span>Loan Limit</div>
      <div class="chip-pill"><span class="chip-icon">📈</span>Savings 8.5%</div>
      <div class="chip-pill"><span class="chip-icon">🎁</span>Win ETB 500</div>
      <div class="chip-pill"><span class="chip-icon">💎</span>Dividends 12%</div>
    </div>
    <div style="font-size:11.5px;color:#52716E;line-height:1.6;">Each chip calls <code style="background:#EBF4F2;padding:1px 5px;border-radius:4px;">sendAiQuickPrompt(text)</code> which fills the input field and immediately triggers <code style="background:#EBF4F2;padding:1px 5px;border-radius:4px;">submitAiChat()</code>. The chat shows a 450ms typing bubble before the bot response appears.</div>

    <div style="margin-top:14px;">
      <div style="font-weight:800;font-size:13px;color:#0A2624;margin-bottom:8px;">Frosted Glass Command Input Bar</div>
      <div style="display:flex;align-items:center;gap:10px;background:#F4F6F5;border:1px solid rgba(21,79,75,.12);border-radius:9999px;padding:5px 6px 5px 14px;box-shadow:inset 0 1px 1px rgba(255,255,255,.8);">
        <span style="color:#00C864;font-size:14px;">✦</span>
        <span style="flex:1;font-size:12px;color:#7A918E;">Ask Vertex AI anything...</span>
        <div style="width:33px;height:33px;border-radius:50%;background:#0D2E2B;color:#53FE7A;display:flex;align-items:center;justify-content:center;font-size:12px;font-weight:800;flex-shrink:0;">→</div>
      </div>
      <div style="font-size:10px;color:#52716E;margin-top:5px;">Focus state: white bg, emerald border, 3px mint glow ring, lifts 1px</div>
    </div>
  </div>

  <div class="card">
    <div style="font-weight:800;font-size:14px;color:#0A2624;margin-bottom:12px;">🧠 Smart Response Engine — 6 Categories</div>
    <table style="width:100%;font-size:11px;border-collapse:collapse;">
      <tr style="background:rgba(21,79,75,.06);">
        <th style="text-align:left;padding:7px 10px;font-size:10px;font-weight:800;color:#154F4B;text-transform:uppercase;border-bottom:1px solid rgba(21,79,75,.12);">Keywords</th>
        <th style="text-align:left;padding:7px 10px;font-size:10px;font-weight:800;color:#154F4B;text-transform:uppercase;border-bottom:1px solid rgba(21,79,75,.12);">Response + Action</th>
      </tr>
      <tr><td style="padding:7px 10px;border-bottom:0.5px solid rgba(21,79,75,.06);font-weight:700;color:#0A2624;">loan / credit / borrow</td><td style="padding:7px 10px;border-bottom:0.5px solid rgba(21,79,75,.06);color:#52716E;">ETB 3,000 pre-approved at 9.5% · → Explore 8 Loan Types</td></tr>
      <tr><td style="padding:7px 10px;border-bottom:0.5px solid rgba(21,79,75,.06);font-weight:700;color:#0A2624;">saving / yield / interest</td><td style="padding:7px 10px;border-bottom:0.5px solid rgba(21,79,75,.06);color:#52716E;">8.5% / Kids 9.5% / Flexible 7.5% · → View Savings Plans</td></tr>
      <tr><td style="padding:7px 10px;border-bottom:0.5px solid rgba(21,79,75,.06);font-weight:700;color:#0A2624;">dividend / share</td><td style="padding:7px 10px;border-bottom:0.5px solid rgba(21,79,75,.06);color:#52716E;">12% annual, ETB 120/share/year · → Manage Shares &amp; Yield</td></tr>
      <tr><td style="padding:7px 10px;border-bottom:0.5px solid rgba(21,79,75,.06);font-weight:700;color:#0A2624;">win / earn / bonus / affiliate</td><td style="padding:7px 10px;border-bottom:0.5px solid rgba(21,79,75,.06);color:#52716E;">Code VTX-WIN8841 · ETB 100 reg + ETB 500 funding · → Win &amp; Earn Hub</td></tr>
      <tr><td style="padding:7px 10px;border-bottom:0.5px solid rgba(21,79,75,.06);font-weight:700;color:#0A2624;">rank / level / prestige / diamond</td><td style="padding:7px 10px;border-bottom:0.5px solid rgba(21,79,75,.06);color:#52716E;">Level 4 Emerald · 2850/3500 XP · 650 XP to Diamond · → View Ranking</td></tr>
      <tr><td style="padding:7px 10px;font-weight:700;color:#0A2624;">(default — any other)</td><td style="padding:7px 10px;color:#52716E;">Overview of all 6 facilities: Deposit, Credit, Loans, Win &amp; Earn, Dividends, Savings</td></tr>
    </table>
    <div style="margin-top:12px;background:#EBF4F2;border-radius:12px;padding:10px;font-size:11px;">
      <b>Floating AI Button:</b> Fixed position bottom-right of dashboard. Teal gradient pill with ✦ sparkle icon and "Ask AI" text. Auto-hides when any modal is open via <code>.ai-modal-hidden</code> CSS class applied by <code>openAiAssistantModal()</code>.
    </div>
  </div>
</div>
"""
    return write_html("PNG_05_AI_Assistant.html", "AI Assistant Feature", body, 1200)


# ─────────────────────────────────────────────────────────────────────────────
# RUN ALL
# ─────────────────────────────────────────────────────────────────────────────
print("\n🏗️  Building Vertex SACCO App Documentation...\n")

pdf_path   = build_master_pdf()
png01_path = build_png_01_hero()
png02_path = build_png_02_registration()
png03_path = build_png_03_dashboard()
png04_path = build_png_04_modals()
png05_path = build_png_05_ai()

print(f"\n✅ All HTML documentation files written to:\n   {OUT_DIR}\n")
print("Files:")
for f in os.listdir(OUT_DIR):
    p = os.path.join(OUT_DIR, f)
    size = os.path.getsize(p)
    print(f"  {f:60s}  {size:>8,} bytes")

print("\n📋 Next step: Use the browser subagent to screenshot each PNG HTML file.")
