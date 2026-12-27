#!/usr/bin/env python3
"""Redraws the README images (needs rsvg-convert). Run from anywhere."""
import pathlib, re, subprocess
HERE = pathlib.Path(__file__).parent
ICONS = HERE.parent / "icons"
FONT = "Helvetica Neue, Helvetica, Arial, sans-serif"

def icon(name, x, y, w):
    svg = (ICONS / f"{name}.svg").read_text()
    for i in set(re.findall(r'id="(\w+)"', svg)):  # keep ids unique per icon
        svg = svg.replace(f'id="{i}"', f'id="{name}-{i}"').replace(f"url(#{i})", f"url(#{name}-{i})")
    return svg.replace("<svg ", f'<svg x="{x}" y="{y}" width="{w}" height="{w}" ', 1)

def text(x, y, s, size, fill="#fff", weight=400, anchor="start"):
    return f'<text x="{x}" y="{y}" font-family="{FONT}" font-size="{size}" font-weight="{weight}" fill="{fill}" text-anchor="{anchor}">{s}</text>'

def box(x, y, w, h, r, fill, extra=""):
    return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}" {extra}/>'

def save(name, w, h, body):
    svg = f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}"><defs>
<linearGradient id="bg" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1d2b53"/><stop offset=".55" stop-color="#43308f"/><stop offset="1" stop-color="#b0467a"/></linearGradient>
<clipPath id="clip"><rect width="{w}" height="{h}" rx="24"/></clipPath></defs><g clip-path="url(#clip)">{body}</g></svg>'''
    subprocess.run(["rsvg-convert", "-w", str(w * 2), "-o", str(HERE / name)], input=svg.encode(), check=True)

# Hero: a menu bar with the three readouts, and the app icons
b = box(0, 0, 1200, 480, 0, "url(#bg)") + box(0, 0, 1200, 46, 0, "#000", 'fill-opacity=".45"')
for x, s, c in ((742, "A", "#ff5a52"), (766, "B", "#ff5a52"), (790, "C", "#34d27b")):
    b += text(x, 31, s, 21, c, 700)
b += text(834, 30, "91.6 GB free", 19, weight=500) + text(976, 30, "Mem 82% · Swap 4.1G", 19, weight=500)
b += text(600, 134, "mac-tools", 64, weight=700, anchor="middle")
b += text(600, 178, "Three tiny native apps for your Mac’s menu bar", 25, "#e3dcff", anchor="middle")
for i, (n, label) in enumerate((("DiskSpaceBar", "Disk Space Bar"), ("MemoryBar", "Memory Bar"), ("SlotBar", "Slot Bar"))):
    x = 320 + i * 280
    b += icon(n, x - 100, 208, 200) + text(x, 438, label, 23, weight=500, anchor="middle")
save("hero.png", 1200, 480, b)

# Slot Bar: sessions wait in a queue for a fixed number of slots
b = box(0, 0, 1200, 380, 0, "#1b1e27")
for x, s in ((190, "Sessions"), (600, "Queue"), (1010, "Heavy slots")):
    b += text(x, 52, s, 22, "#aeb6c8", 500, "middle")
for i, s in enumerate(("jest, all tests", "yarn install", "xcodebuild", "tsc")):
    y = 80 + i * 68
    b += box(60, y, 260, 52, 12, "#2d3342") + text(190, y + 34, s, 21, anchor="middle")
def arrow(a, z, y=206):
    return f'<path d="M{a} {y}H{z}M{z-14} {y-12}L{z} {y}L{z-14} {y+12}" fill="none" stroke="#7d879c" stroke-width="4" stroke-linecap="round" stroke-linejoin="round"/>'
b += arrow(348, 432)
for i, (n, s) in enumerate((("1", "xcodebuild"), ("2", "tsc"))):
    y = 140 + i * 74
    b += box(460, y, 280, 58, 12, "#4a3a12") + text(484, y + 38, n, 22, "#ffc53d", 700) + text(616, y + 37, s, 21, anchor="middle")
b += arrow(768, 852)
for i, (k, s) in enumerate((("A", "jest, all tests"), ("B", "yarn install"))):
    y = 132 + i * 82
    b += box(880, y, 270, 66, 14, "#d93733") + text(904, y + 44, k, 28, weight=700) + text(1036, y + 41, s, 21, anchor="middle")
save("slots.png", 1200, 380, b)
