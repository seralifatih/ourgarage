# Writes the guide diagrams in public/guides/ as plain SVG.
#
#   python scripts/make-diagrams.py
#
# Each diagram has its own background and follows the site palette, with a
# prefers-color-scheme block for dark mode (works in <img>). Outputs are
# committed; CI never runs this.
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "public" / "guides"
OUT.mkdir(parents=True, exist_ok=True)

STYLE = """<style>
.bg{fill:#f3f7f6}.ink{fill:#16201f}.muted{fill:#55625f}.acc{fill:#0b7d72}
.sl{stroke:#55625f}.si{stroke:#16201f}.sa{stroke:#0b7d72}
.body{fill:#ffffff;stroke:#55625f}.tire{fill:#2b3533}.tiretext{fill:#e6eeec}.hl{fill:#5fd3c4}
.metal{fill:#b8c3c0}.pad{fill:#55625f}.plate{fill:#16201f}.cal{fill:#dbe4e2;stroke:#55625f}
.hole{fill:#f3f7f6}
text{font-family:system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
.mono{font-family:ui-monospace,"SF Mono",Menlo,Consolas,monospace}
@media (prefers-color-scheme:dark){
.bg,.hole{fill:#18211f}.ink{fill:#e6eeec}.muted{fill:#9db0ac}.acc{fill:#5fd3c4}
.sl{stroke:#9db0ac}.si{stroke:#e6eeec}.sa{stroke:#5fd3c4}
.body{fill:#0e1413;stroke:#9db0ac}.tire{fill:#3a4643}.metal{fill:#6f7c79}.pad{fill:#9db0ac}
.plate{fill:#e6eeec}.cal{fill:#2a3634;stroke:#9db0ac}}
</style>"""
MARK = ('<defs><marker id="ah" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" '
        'markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" class="acc"/></marker></defs>')


def write(name, w, h, title, inner):
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" '
           f'role="img" aria-labelledby="t"><title id="t">{title}</title>{STYLE}{MARK}'
           f'<rect class="bg" width="{w}" height="{h}" rx="12"/>{inner}</svg>\n')
    (OUT / name).write_text(svg, encoding="utf8")
    print("wrote", name)


# ---------------------------------------------------------------- tire rotation
FL, FR, RL, RR = (56, 79), (144, 79), (56, 161), (144, 161)


def car(ox, oy, t1, t2, arrows):
    g = [f'<g transform="translate({ox},{oy})">',
         '<text x="100" y="24" text-anchor="middle" font-size="12" class="muted">&#9650; Front</text>',
         '<rect class="body" x="64" y="36" width="72" height="168" rx="26" stroke-width="1.5"/>']
    for cx, cy in (FL, FR, RL, RR):
        g.append(f'<rect class="tire" x="{cx - 8}" y="{cy - 17}" width="16" height="34" rx="4"/>')
    for x1, y1, x2, y2, both in arrows:
        start = ' marker-start="url(#ah)"' if both else ''
        g.append(f'<line class="sa" x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke-width="2.2"{start} marker-end="url(#ah)"/>')
    g.append(f'<text x="100" y="224" text-anchor="middle" font-size="14" font-weight="600" class="ink">{t1}</text>')
    g.append(f'<text x="100" y="240" text-anchor="middle" font-size="12" class="muted">{t2}</text></g>')
    return "".join(g)


down = [(56, 100, 56, 140, 0), (144, 100, 144, 140, 0)]
up = [(56, 140, 56, 100, 0), (144, 140, 144, 100, 0)]
write("tire-rotation-patterns.svg", 400, 500,
      "Four tire rotation patterns: forward cross, rearward cross, X pattern and front to back",
      car(0, 0, "Forward cross", "Most front-wheel drive", down + [(66, 150, 134, 92, 0), (134, 150, 66, 92, 0)])
      + car(200, 0, "Rearward cross", "RWD, many AWD and 4WD", up + [(66, 92, 134, 150, 0), (134, 92, 66, 150, 0)])
      + car(0, 250, "X pattern", "Some FWD and AWD cars", [(66, 92, 134, 150, 1), (134, 92, 66, 150, 1)])
      + car(200, 250, "Front to back", "Directional tires, same side", [(56, 102, 56, 138, 1), (144, 102, 144, 138, 1)]))

# ---------------------------------------------------------------- DOT date code
write("tire-dot-date-code.svg", 400, 222,
      "Tire DOT code on a sidewall. The last four digits, 2419, mean the tire was made in week 24 of 2019", """
<text x="200" y="28" text-anchor="middle" font-size="13" class="muted">Tire sidewall</text>
<rect class="tire" x="12" y="40" width="376" height="64" rx="32"/>
<text x="40" y="79" font-size="19" class="mono tiretext">DOT U2LL LMLR</text>
<text x="214" y="79" font-size="22" font-weight="700" text-anchor="middle" class="mono hl">24</text>
<text x="241" y="79" font-size="22" font-weight="700" text-anchor="middle" class="mono hl">19</text>
<line class="sl" x1="110" y1="108" x2="110" y2="190" stroke-width="1.5"/>
<text x="104" y="186" text-anchor="end" font-size="12" class="muted">Maker, plant</text><text x="104" y="200" text-anchor="end" font-size="12" class="muted">and size codes</text>
<line class="sa" x1="214" y1="108" x2="214" y2="150" stroke-width="2"/>
<line class="sa" x1="241" y1="108" x2="241" y2="150" stroke-width="2"/>
<text x="207" y="168" text-anchor="end" font-size="14" font-weight="600" class="ink">Week 24</text>
<text x="248" y="168" font-size="14" font-weight="600" class="ink">of 2019</text>
<text x="300" y="196" text-anchor="middle" font-size="12" class="muted">Last four digits:</text><text x="300" y="210" text-anchor="middle" font-size="12" class="muted">when it was made</text>""")


# ---------------------------------------------------------------- tread depth
def tread(ox, rib, l1, l2, l3):
    base = 130
    g = [f'<g transform="translate({ox},0)">', f'<rect class="pad" x="14" y="{base}" width="105" height="22" rx="3"/>']
    for i in range(4):
        g.append(f'<rect class="pad" x="{14 + i * 28}" y="{base - rib}" width="21" height="{rib + 1}" rx="2"/>')
    g.append(f'<line class="sa" x1="126" y1="{base - rib}" x2="126" y2="{base}" stroke-width="2"/>')
    g.append(f'<text x="66" y="178" text-anchor="middle" font-size="13" font-weight="600" class="ink">{l1}</text>')
    g.append(f'<text x="66" y="194" text-anchor="middle" font-size="12" class="muted">{l2}</text>')
    g.append(f'<text x="66" y="209" text-anchor="middle" font-size="12" class="muted">{l3}</text></g>')
    return "".join(g)


write("tire-tread-depth.svg", 400, 224,
      "Tread depth compared: a new tire, a tire at 4/32 inch and a tire at 2/32 inch",
      '<text x="200" y="30" text-anchor="middle" font-size="13" class="muted">Tread depth, cross-section (not to scale)</text>'
      + tread(0, 48, "New tire", "Full tread", "")
      + tread(133, 16, "4/32 inch", "Replace soon, especially", "for rain or snow")
      + tread(266, 8, "2/32 inch", "Replace now: legal", "minimum in most states"))

# ---------------------------------------------------------------- disc brake
write("disc-brake-parts.svg", 400, 262,
      "Cross-section of a disc brake: the caliper's piston pushes two brake pads against the rotor", """
<text x="200" y="24" text-anchor="middle" font-size="13" class="muted">Disc brake, cut through the caliper</text>
<path class="cal" stroke-width="1.5" d="M118,44 H282 V170 H244 V66 H156 V170 H118 Z"/>
<rect class="metal" x="189" y="78" width="22" height="170" rx="2"/>
<rect class="plate" x="160" y="92" width="5" height="70"/><rect class="pad" x="165" y="92" width="22" height="70" rx="2"/>
<rect class="plate" x="235" y="92" width="5" height="70"/><rect class="pad" x="213" y="92" width="22" height="70" rx="2"/>
<rect class="hole sa" x="126" y="104" width="22" height="46" rx="3" stroke-width="2"/>
<line class="sa" x1="137" y1="127" x2="158" y2="127" stroke-width="2.2" marker-end="url(#ah)"/>
<line class="sa" x1="36" y1="127" x2="118" y2="127" stroke-width="3"/>
<text x="36" y="117" font-size="12" class="muted">Brake fluid</text><text x="36" y="145" font-size="12" class="muted">from the hose</text>
<line class="sl" x1="282" y1="56" x2="298" y2="56" stroke-width="1"/><text x="302" y="60" font-size="13" class="ink">Caliper</text>
<line class="sl" x1="232" y1="152" x2="298" y2="186" stroke-width="1"/><text x="302" y="190" font-size="13" class="ink">Brake pads</text>
<line class="sl" x1="211" y1="230" x2="298" y2="230" stroke-width="1"/><text x="302" y="234" font-size="13" class="ink">Rotor (disc)</text>
<line class="sl" x1="130" y1="150" x2="104" y2="186" stroke-width="1"/><text x="104" y="202" text-anchor="end" font-size="13" class="ink">Piston</text>""")


# ---------------------------------------------------------------- whichever comes first
def X(m): return 50 + m * (320 / 12)
def Y(mi): return 210 - mi * (160 / 8000)


ticks = "".join(f'<text x="{X(m):.0f}" y="226" text-anchor="middle" font-size="12" class="muted">{m}</text>' for m in (0, 3, 6, 9, 12))
write("oil-change-whichever-first.svg", 400, 262,
      "Example: with a 7,500-mile or 12-month oil interval, a commuter is due by miles at month 7 and a low-mileage car is due by time at month 12", f"""
<line class="sl" x1="50" y1="210" x2="372" y2="210" stroke-width="1.2"/>
<line class="sl" x1="50" y1="40" x2="50" y2="210" stroke-width="1.2"/>
{ticks}
<text x="211" y="248" text-anchor="middle" font-size="12" class="muted">Months since last oil change</text>
<text transform="translate(24,125) rotate(-90)" text-anchor="middle" font-size="12" class="muted">Miles driven</text>
<line class="sl" x1="50" y1="{Y(7500):.1f}" x2="372" y2="{Y(7500):.1f}" stroke-width="1.2" stroke-dasharray="5 4"/>
<text x="56" y="{Y(7500) - 6:.1f}" font-size="12" class="muted">7,500-mile limit</text>
<line class="sl" x1="{X(12):.1f}" y1="40" x2="{X(12):.1f}" y2="210" stroke-width="1.2" stroke-dasharray="5 4"/>
<text x="{X(12) - 4:.1f}" y="34" text-anchor="end" font-size="12" class="muted">12-month limit</text>
<line class="sa" x1="50" y1="210" x2="{X(7):.1f}" y2="{Y(7500):.1f}" stroke-width="2.5"/>
<circle class="acc" cx="{X(7):.1f}" cy="{Y(7500):.1f}" r="5"/>
<text x="{X(7) + 8:.1f}" y="{Y(7500) + 22:.1f}" font-size="12" font-weight="600" class="ink">Commuter: due by</text>
<text x="{X(7) + 8:.1f}" y="{Y(7500) + 37:.1f}" font-size="12" font-weight="600" class="ink">miles at month 7</text>
<line class="si" x1="50" y1="210" x2="{X(12):.1f}" y2="{Y(3000):.1f}" stroke-width="2.5"/>
<circle class="ink" cx="{X(12):.1f}" cy="{Y(3000):.1f}" r="5"/>
<text x="{X(12) - 8:.1f}" y="{Y(3000) - 30:.1f}" text-anchor="end" font-size="12" font-weight="600" class="ink">Low-mileage car: due by</text>
<text x="{X(12) - 8:.1f}" y="{Y(3000) - 15:.1f}" text-anchor="end" font-size="12" font-weight="600" class="ink">time at month 12</text>""")
