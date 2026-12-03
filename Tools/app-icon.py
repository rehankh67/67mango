import math, sys
W = 1024
lean = float(sys.argv[1]) if len(sys.argv) > 1 else 0.00042
DX = -62
def bend(p):
    x, y = p
    h = max(0, 900 - y)              # more lean higher up, like the wind pushing the crown
    return (x + lean * h * h * 0.55 + DX, y + lean * h * h * 0.06)
def chaikin(pts, n=3, closed=True):
    for _ in range(n):
        out = []
        m = len(pts)
        rng = range(m) if closed else range(m - 1)
        for i in rng:
            a, b = pts[i], pts[(i + 1) % m]
            out += [(a[0]*0.75+b[0]*0.25, a[1]*0.75+b[1]*0.25), (a[0]*0.25+b[0]*0.75, a[1]*0.25+b[1]*0.75)]
        pts = out
    return pts
def tier(top, bot, wl, wr, cx=512, j=0):
    # apex; downwind side sags then flicks out and up with the wind; underside scalloped;
    # upwind side short and swept back toward the trunk
    h = bot - top
    return [
        (cx, top),
        (cx + wr*0.30, top + h*0.40),
        (cx + wr*0.66, top + h*0.74),
        (cx + wr*0.98, top + h*0.80 - j),      # downwind tip, lifted by the gust
        (cx + wr*1.10, top + h*0.74 - j),
        (cx + wr*0.86, bot - 2),
        (cx + wr*0.55, bot - 14),
        (cx + wr*0.28, bot + 6),
        (cx - wl*0.05, bot - 10),
        (cx - wl*0.40, bot + 4),
        (cx - wl*0.78, bot - 16),              # upwind tip, tucked and pointing downwind
        (cx - wl*0.62, top + h*0.66),
        (cx - wl*0.30, top + h*0.36),
    ]
tiers = [
    (150, 365, 105, 165, 10),
    (255, 505, 150, 225, 16),
    (380, 655, 205, 290, 12),
    (510, 805, 255, 350, 20),
]
def path(pts):
    return "M" + " L".join(f"{x:.1f},{y:.1f}" for x, y in pts) + " Z"
shapes = []
for t in tiers:
    a, b, l, r, j = t
    pts = chaikin(tier(a, b, l, r, j=j), 3)
    shapes.append(path([bend(p) for p in pts]))
# trunk: a slightly curved, tapering stem with a soft rounded foot
trunk_l = [(488, 905), (492, 820), (500, 740), (506, 690)]
trunk_r = [(524, 690), (530, 740), (536, 820), (540, 905)]
trunk = chaikin([bend(p) for p in trunk_l + trunk_r], 2)
# centre vein and a few branch lines in white, curved with the bend
def line(pts):
    pts = chaikin([bend(p) for p in pts], 3, closed=False)
    return "M" + " L".join(f"{x:.1f},{y:.1f}" for x, y in pts)
veins = [line([(512, 210), (512, 400), (512, 560), (512, 700)])]
for (y, l, r) in [(330, 70, 95), (460, 105, 135), (600, 140, 180), (740, 170, 215)]:
    veins.append(line([(512, y - 30), (512 + r*0.45, y - 5), (512 + r, y + 20)]))
    veins.append(line([(512, y - 30), (512 - l*0.45, y - 8), (512 - l, y + 14)]))
# a couple of wind strokes off the windward side
def gust(pts):
    pts = chaikin(pts, 4, closed=False)
    return "M" + " L".join(f"{x:.1f},{y:.1f}" for x, y in pts)
# two gusts sweeping in from the left, the top one curling at its end
wind = [gust([(96, 250), (190, 232), (290, 240), (352, 222), (366, 196), (344, 184), (326, 200)]),
        gust([(118, 352), (206, 340), (286, 348)])]
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{W}" viewBox="0 0 {W} {W}">
<rect width="{W}" height="{W}" fill="#ffffff"/>
<g fill="#111111" stroke="#111111" stroke-width="10" stroke-linejoin="round">
{''.join(f'<path d="{d}"/>' for d in shapes)}
<path d="{path(trunk)}"/>
</g>
<g fill="none" stroke="#ffffff" stroke-width="9" stroke-linecap="round">
{''.join(f'<path d="{d}"/>' for d in veins)}
</g>
<g fill="none" stroke="#111111" stroke-width="13" stroke-linecap="round" stroke-linejoin="round" opacity="0.9">
{''.join(f'<path d="{d}"/>' for d in wind)}
</g>
</svg>'''
open("icon.svg", "w").write(svg)
