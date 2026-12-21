#!/usr/bin/env python3
"""Draws the README's pictures as SVG, into docs/images/.

Each picture is a small HTML page in the site's own style. Chrome prints it to
PDF and pdftocairo turns that into an SVG whose text is outlines, so GitHub
shows the same letters on every machine.

Needs Google Chrome, pdftocairo (poppler) and svgo.
"""
import pathlib
import random
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "images"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"

site = (ROOT / "docs" / "index.html").read_text()


def logo(colour):
    return re.search(r'<svg class="lg"[^>]*color:%s[^>]*>.*?</svg>' % colour, site, re.S).group(0)


CODEX, CLAUDE, ANTIGRAVITY = logo("#10A37F"), logo("#D97757"), logo("#4285F4")

BASE = """
@page{size:__W__px __H__px;margin:0}
*{box-sizing:border-box;-webkit-print-color-adjust:exact;print-color-adjust:exact}
html,body{margin:0}
body{position:relative;width:__W__px;height:__H__px;overflow:hidden;color:#0b0b0b;font:12px/1.7 ui-monospace,"SF Mono",Menlo,monospace}
p{margin:0}
.sys{font-family:-apple-system,"SF Pro Text",system-ui,sans-serif}
.mb{display:inline-flex;gap:5px;align-items:center;height:40px;padding:0 12px;border-radius:10px;background:#161616;color:#ff9f0a;font-weight:600;font-size:17px;font-variant-numeric:tabular-nums}
.mb .lg{flex:none;width:17px;height:17px}
"""

# The dropdown, redrawn from docs/images/menu.png: same numbers, sizes and colours.
DROPDOWN_CSS = """
.dd{position:relative;width:340px;height:258px}
.dd .sh{position:absolute;background:rgba(0,0,0,.014)}
.dd .face{position:absolute;inset:0;border-radius:12px;background:#fff}
.dd div{position:absolute;white-space:nowrap}
.dd .lg{position:absolute;left:15px;width:14px;height:14px}
.dd .n{left:36px;font-weight:600;font-size:13px;line-height:18px;color:#272727}
.dd .n span{margin-left:6px;font-weight:400;font-size:11px;color:#808080}
.dd .g{left:14px;font-weight:500;font-size:12px;line-height:16px;color:#272727}
.dd .p{right:14px;font-weight:700;font-size:14px;line-height:18px;font-variant-numeric:tabular-nums}
.dd .o{color:#ba6024}
.dd .y{color:#a17b27}
.dd .t{left:14px;width:312px;height:6px;border-radius:3px;background:#e3e3e3;overflow:hidden}
.dd .t i{position:absolute;top:0;bottom:0;border-radius:0 3px 3px 0}
.dd .t .u{left:0;background:#4d4d4d;border-radius:0}
.dd .k{width:1.5px;height:11px;border-radius:1px;background:#1c1c1c}
.dd .s{left:14px;right:14px;display:flex;justify-content:space-between;font-size:10.5px;line-height:14px;color:#808080}
.dd .m{font-weight:500;font-size:12px;line-height:16px;color:#8a8a8a}
"""


def bar(top, left_pct, pace_pct, colour):
    """One quota bar: filled to what is left, coloured past the even-pace tick."""
    return (
        '<div class="t" style="top:%gpx"><i style="left:%g%%;width:%g%%;background:%s"></i><i class="u" style="width:%g%%"></i></div>'
        '<div class="k" style="top:%gpx;left:%gpx"></div>'
    ) % (top, pace_pct, left_pct - pace_pct, colour, pace_pct, top - 2.5, 14 + 3.12 * pace_pct - 0.75)


def subline(top, left, right, cls="s"):
    return '<div class="s %s" style="top:%gpx"><span>%s</span><span>%s</span></div>' % (cls, top, left, right)


def dropdown():
    shadow = "".join(
        '<div class="sh" style="inset:%dpx;top:%dpx;bottom:%dpx;border-radius:%dpx"></div>' % (-i, 7 - i, -7 - i, 12 + i)
        for i in range(1, 15)
    )
    rows = [
        CODEX.replace('class="lg"', 'class="lg" style="top:17px"', 1).replace('style="color:#10A37F"', 'color="#10A37F"'),
        '<div class="n" style="top:15px">Codex<span>pro</span></div><div class="p o" style="top:15px">53%</div>',
        bar(37, 53, 12.2, "#e49141"),
        subline(47, "week · resets in 20h30m", "5h 64%"),
        CLAUDE.replace('class="lg"', 'class="lg" style="top:92px"', 1).replace('style="color:#D97757"', 'color="#D97757"'),
        '<div class="n" style="top:90px">Claude<span>max</span></div><div class="p y" style="top:90px">69%</div>',
        bar(112, 69, 45.2, "#edc748"),
        subline(122, "week · resets in 3d4h", "5h 72%"),
        ANTIGRAVITY.replace('class="lg"', 'class="lg" style="top:165px"', 1).replace('style="color:#4285F4"', 'color="#4285F4"'),
        '<div class="n" style="top:163px">Antigravity<span>pro</span></div>',
        '<div class="g" style="top:186px">Gemini</div><div class="p y" style="top:185px">67%</div>',
        bar(206, 67, 57.7, "#edc748"),
        subline(216, "week · resets in 4d1h", "5h 80%"),
        subline(236, "Claude and GPT", "back in 2d7h", "m"),
    ]
    return '<div class="dd sys">%s<div class="face"></div>%s</div>' % (shadow, "".join(rows))


TITLE = '<span class="mb sys">' + CODEX + "53% 20h30m</span>"

HERO = (
    """
<style>"""
    + DROPDOWN_CSS
    + """
body{background:#f5c518}
.roll{position:absolute;left:44px;top:0;width:350px;height:410px;padding:22px 30px 0;background:#fff;
 clip-path:polygon(0 0,100% 0,100% 100%,__TEETH__,0 100%)}
.store{text-align:center;font-weight:700;letter-spacing:.3em}
.c{text-align:center}
h1{margin:16px 0 0;font:900 68px/.8 "Helvetica Neue",Helvetica,Arial,sans-serif;letter-spacing:-.065em;text-align:center;text-transform:uppercase}
h1 s{text-decoration-thickness:.07em}
.sec{margin-top:16px;padding-top:13px;border-top:1px dashed #777}
.l{display:flex;justify-content:space-between}
.tot{color:#c2281d;font-weight:700;font-size:14px;text-transform:uppercase}
.stage{position:absolute;left:394px;right:0;top:0;bottom:0;display:grid;place-content:center;justify-items:center;gap:12px}
</style>
<div class="roll">
 <p class="store">LEFT</p>
 <p class="c">the dashboard for tokenmaxxing</p>
 <h1>Leave<br>nothing<br><s>left.</s></h1>
 <div class="sec">
  <p class="l"><span>ChatGPT Pro ($100)</span><span>41% unused</span></p>
  <p class="l"><span>Claude Max ($100)</span><span>24% unused</span></p>
  <p class="l"><span>Google AI Pro ($20)</span><span>9% unused</span></p>
  <p class="l tot"><span>Tip to your AI vendors</span><span>$66.80</span></p>
 </div>
</div>
<div class="stage">__TITLE__ __DROPDOWN__</div>
"""
)

BUTTON = """
<style>
body{background:#0b0b0b;display:grid;place-items:center;color:#f5c518;font:800 15px "Helvetica Neue",Helvetica,Arial,sans-serif;text-transform:uppercase;letter-spacing:.01em}
</style>
Get it for macOS
"""

# One bar, enlarged, with what a reader has to know to read it.
BAR = """
<style>
body{color:__INK__;font:13px/1.35 -apple-system,"SF Pro Text",system-ui,sans-serif}
div{position:absolute}
.track{left:60px;top:92px;width:720px;height:14px;border-radius:7px;background:__TRACK__;overflow:hidden}
.track i{position:absolute;top:0;bottom:0}
.over{left:45%;width:24%;background:__YELLOW__;border-radius:0 7px 7px 0}
.used{left:0;width:45%;background:__FILL__}
.tick{left:383px;top:86px;width:3px;height:26px;border-radius:1.5px;background:__INK__}
.br{height:7px;border:1.5px solid}
.top{border-bottom:0;left:386px;width:171px;top:72px;color:__AMBER__;border-radius:3px 3px 0 0}
.bot{border-top:0;left:60px;width:497px;top:150px;color:__MUTED__;border-radius:0 0 3px 3px}
.lb{white-space:nowrap}
.lb b{font-weight:700}
.lb span{color:__MUTED__}
.a{left:386px;top:22px;color:__AMBER__}
.a b{display:block;font-size:15px}
.a span{color:__AMBER__}
.b{left:392px;top:113px}
.c{left:60px;width:497px;top:163px;text-align:center}
.c b{font-size:15px}
.foot{left:60px;right:60px;bottom:10px;display:flex;gap:26px;align-items:center;color:__MUTED__}
.foot b{color:__INK__;font-weight:600}
.chip{display:inline-block;width:34px;height:9px;margin-right:8px;border-radius:5px;vertical-align:1px}
</style>
<div class="lb a"><b>Yellow: going unused</b><span>past the tick, and lost when the plan resets</span></div>
<div class="br top"></div>
<div class="track"><i class="over"></i><i class="used"></i></div>
<div class="tick"></div>
<div class="lb b"><b>The tick</b> <span>is where an even pace would be</span></div>
<div class="br bot"></div>
<div class="lb c"><b>69%</b> <span>of the plan is left</span></div>
<div class="foot">
 <span><i class="chip" style="background:__ORANGE__"></i><b>Orange</b> means the reset is close</span>
 <span><i class="chip" style="background:__FILL__"></i><b>No colour</b> for running low</span>
</div>
"""

# How a 5h window started early moves the reset, for the Auto Ask section.
ASK = """
<style>
body{color:__INK__;font:13px/1.35 -apple-system,"SF Pro Text",system-ui,sans-serif}
div{position:absolute;white-space:nowrap}
.h{left:60px;font-weight:700}
.n{right:60px;color:__MUTED__}
.lane{left:60px;width:720px;height:40px;background:__LANE__}
.win{width:450px;height:40px;background:__WINDOW__}
.end{width:3px;height:50px;background:__INK__}
.work,.wait{height:24px;line-height:24px;text-align:center;font-weight:600}
.work{background:__INK__;color:__PAPER__}
.wait{background:#c2281d;color:#fff}
.hi{left:60px;width:34px;height:40px;line-height:40px;text-align:center;font-weight:700;background:#f5c518;color:#0b0b0b}
.t{top:190px;color:__MUTED__;transform:translateX(-50%)}
.t:first-of-type{transform:none}
.foot{left:60px;top:212px;color:__MUTED__}
.chip{position:static;display:inline-block;width:26px;height:10px;margin:0 8px 0 0;vertical-align:-1px}
.chip+.chip,.foot .gap{margin-left:22px}
</style>
<div class="h" style="top:8px">Without Auto Ask</div><div class="n" style="top:8px">the 5h window starts when you do</div>
<div class="lane" style="top:32px"></div><div class="win" style="top:32px;left:240px"></div><div class="end" style="top:27px;left:689px"></div><div class="work" style="top:40px;left:240px;width:180px">work</div><div class="wait" style="top:40px;left:420px;width:270px">wait 3h</div><div class="work" style="top:40px;left:690px;width:90px"></div>
<div class="h" style="top:98px">With Auto Ask</div><div class="n" style="top:98px">Left starts it at 7:00, so it resets at 12:00</div>
<div class="lane" style="top:122px"></div><div class="win" style="top:122px;left:60px"></div><div class="end" style="top:117px;left:509px"></div><div class="work" style="top:130px;left:240px;width:180px">work</div><div class="wait" style="top:130px;left:420px;width:90px">wait 1h</div><div class="work" style="top:130px;left:510px;width:270px">work</div><div class="hi" style="top:122px">hi</div>
<div class="t" style="left:60px">7:00</div><div class="t" style="left:240px">9:00</div><div class="t" style="left:420px">11:00</div><div class="t" style="left:510px">12:00</div><div class="t" style="left:690px">14:00</div>
<div class="foot"><i class="chip" style="background:__WINDOW__"></i>5h window<i class="chip gap" style="background:#c2281d"></i>out of quota, waiting for the reset</div>
"""
# The Graph window's week chart, with the three plans of the dropdown above:
# (name, colour, % of the week gone, % used, seed of its line, where its label sits).
PLANS = [
    ("Codex", "#10A37F", 87.8, 47, 7, (10, 4, "start")),
    ("Claude", "#D97757", 54.8, 31, 2, (8, 21, "start")),
    ("Antigravity", "#4285F4", 42.3, 33, 5, (10, -4, "start")),
]
PLOT = dict(x=70, y=44, w=710, h=230)


def at(progress, used):
    return PLOT["x"] + PLOT["w"] * progress / 100, PLOT["y"] + PLOT["h"] * (1 - used / 100)


def week_line(seed, progress, used):
    """Use over the week so far, shaped like real use: bursts in the day, flat nights."""
    rng = random.Random(seed)
    steps = int(336 * progress / 100)
    weights = [0 if i % 48 < 16 else (rng.random() * 3 if rng.random() < 0.3 else 0.1 * rng.random()) for i in range(steps)]
    total, running, points = sum(weights), 0, [at(0, 0)]
    for i, weight in enumerate(weights):
        running += weight
        points.append(at(progress * (i + 1) / steps, used * running / total))
    return " ".join("%.1f,%.1f" % point for point in points)


def graph():
    parts = []
    for used in (0, 25, 50, 75, 100):
        x, y = at(0, used)
        parts.append('<line class="grid" x1="%g" y1="%g" x2="%g" y2="%g"/>' % (x, y, x + PLOT["w"], y))
        parts.append('<text class="ax" x="%g" y="%g" text-anchor="end">%d%%</text>' % (x - 10, y + 4, used))
    for day in range(8):
        x, y = at(day * 100 / 7, 0)
        parts.append('<line class="grid day" x1="%g" y1="%g" x2="%g" y2="%g"/>' % (x, PLOT["y"], x, y))
        label = "start" if day == 0 else "reset" if day == 7 else "day %d" % day
        parts.append('<text class="ax" x="%g" y="%g" text-anchor="middle">%s</text>' % (x, y + 20, label))
    parts.append('<line class="pace" x1="%g" y1="%g" x2="%g" y2="%g"/>' % (at(0, 0) + at(100, 100)))
    for name, colour, progress, used, seed, (dx, dy, anchor) in PLANS:
        x, y = at(progress, used)
        parts.append('<polyline class="use" stroke="%s" points="%s"/>' % (colour, week_line(seed, progress, used)))
        parts.append('<circle cx="%g" cy="%g" r="4.5" fill="%s"/>' % (x, y, colour))
        parts.append('<text class="name" x="%g" y="%g" fill="%s" text-anchor="%s">%s %d%%</text>'
                     % (x + dx, y + dy, colour, anchor, name, used))
    # What the gap under the pace line means, on the plan closest to its reset.
    progress, used = PLANS[0][2:4]
    x, top = at(progress, progress)
    bottom = at(progress, used)[1]
    parts.append('<line class="gap" x1="%g" y1="%g" x2="%g" y2="%g"/>' % (x, top + 4, x, bottom - 9))
    parts.append('<text class="unused" x="%g" y="%g" text-anchor="end">%d%% going unused</text>'
                 % (x - 12, bottom - 22, round(progress - used)))
    x, y = at(0, 0)
    parts.append('<line class="pace" x1="%g" y1="%g" x2="%g" y2="%g"/>' % (x, y + 47, x + 22, y + 47))
    parts.append('<text class="ax" x="%g" y="%g">Even pace. Under it, quota is going unused</text>' % (x + 30, y + 51))
    return "".join(parts)


GRAPH = (
    """
<style>
text{font:12px -apple-system,"SF Pro Text",system-ui,sans-serif;font-variant-numeric:tabular-nums}
.ax{fill:__MUTED__}
.grid{stroke:__TRACK__;stroke-width:1}
.day{stroke-opacity:.55}
.pace{stroke:__MUTED__;stroke-width:1.2;stroke-dasharray:5 4}
.use{fill:none;stroke-width:2.4;stroke-linejoin:round;stroke-linecap:round}
.name{font-weight:600}
.gap{stroke:__YELLOW__;stroke-width:5;stroke-linecap:round}
.unused{fill:__AMBER__;font-weight:700;font-size:15px}
</style>
<svg width="840" height="340" viewBox="0 0 840 340">"""
    + graph()
    + "</svg>"
)

# GitHub's own text colours, so the figure sits in the page in either theme.
LIGHT = dict(INK="#1f2328", MUTED="#59636e", TRACK="#e3e3e3", FILL="#4d4d4d", YELLOW="#edc748", AMBER="#9a6f00", ORANGE="#e49141", PAPER="#ffffff", LANE="#f1efe7", WINDOW="#dedbd0")
DARK = dict(INK="#f0f6fc", MUTED="#9198a1", TRACK="#3a3d42", FILL="#c9ccd1", YELLOW="#f5c518", AMBER="#f5c518", ORANGE="#ff9f0a", PAPER="#0d1117", LANE="#1c2128", WINDOW="#3a3d42")

teeth = ",".join(
    "%.3f%% %s" % (100 - i * 100 / 38, "calc(100% - 11px)" if i % 2 else "100%") for i in range(1, 38)
)


def page(body, width, height, **values):
    html = "<!doctype html><meta charset=utf-8><style>%s</style>%s" % (BASE, body)
    values.update(W=str(width), H=str(height), TITLE=TITLE, DROPDOWN=dropdown(), TEETH=teeth)
    for key, value in values.items():
        html = html.replace("__%s__" % key, value)
    return html


JOBS = [
    ("readme-hero", page(HERO, 880, 440)),
    ("readme-download", page(BUTTON, 280, 50)),
    ("readme-bar-light", page(BAR, 840, 250, **LIGHT)),
    ("readme-bar-dark", page(BAR, 840, 250, **DARK)),
    ("readme-auto-ask-light", page(ASK, 840, 236, **LIGHT)),
    ("readme-auto-ask-dark", page(ASK, 840, 236, **DARK)),
    ("readme-graph-light", page(GRAPH, 840, 340, **LIGHT)),
    ("readme-graph-dark", page(GRAPH, 840, 340, **DARK)),
]

with tempfile.TemporaryDirectory() as tmp:
    tmp = pathlib.Path(tmp)
    for name, html in JOBS:
        if len(sys.argv) > 1 and name not in sys.argv[1:]:
            continue
        (tmp / "page.html").write_text(html)
        pdf, svg = tmp / "page.pdf", OUT / (name + ".svg")
        subprocess.run(
            [CHROME, "--headless=new", "--disable-gpu", "--no-pdf-header-footer", "--user-data-dir=%s" % (tmp / "profile"),
             "--print-to-pdf=%s" % pdf, (tmp / "page.html").as_uri()],
            check=True, capture_output=True, timeout=120)
        subprocess.run(["pdftocairo", "-svg", "-f", "1", "-l", "1", str(pdf), str(svg)], check=True)
        subprocess.run(["svgo", "--multipass", "-q", str(svg)], check=True)
        print(name, svg.stat().st_size, "bytes")
