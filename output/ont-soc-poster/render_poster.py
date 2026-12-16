#!/usr/bin/env python3
"""Render a 9:16 Chinese short-video poster about flashable carrier ONT SoCs."""
from pathlib import Path
from math import sin, cos, pi
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageOps
import random

S = 2
W, H = 1080, 1920
OUT = Path(__file__).resolve().parent
random.seed(7581)


def sc(v):
    return int(round(v * S))


def box(values):
    return tuple(sc(v) for v in values)


def pts(values):
    return [(sc(x), sc(y)) for x, y in values]


FONT_CJK_REG = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
FONT_CJK_BOLD = "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc"
FONT_LATIN = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
FONT_LATIN_BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
FONT_MONO = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
FONT_MONO_BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf"


def font(size, kind="cjk"):
    paths = {
        "cjk": FONT_CJK_REG,
        "bold": FONT_CJK_BOLD,
        "latin": FONT_LATIN,
        "latin-bold": FONT_LATIN_BOLD,
        "mono": FONT_MONO,
        "mono-bold": FONT_MONO_BOLD,
    }
    kwargs = {"index": 2} if kind in ("cjk", "bold") else {}
    return ImageFont.truetype(paths[kind], sc(size), **kwargs)


def layer():
    return Image.new("RGBA", (W * S, H * S), (0, 0, 0, 0))


def text(im, xy, value, size, fill, kind="cjk", anchor="la", stroke=0, stroke_fill=None):
    d = ImageDraw.Draw(im)
    d.text((sc(xy[0]), sc(xy[1])), value, font=font(size, kind), fill=fill,
           anchor=anchor, stroke_width=sc(stroke), stroke_fill=stroke_fill)


def centered(im, x, y, value, size, fill, kind="cjk", **kwargs):
    text(im, (x, y), value, size, fill, kind, "ma", **kwargs)


def rounded(im, rect, radius, fill, outline=None, width=1):
    ImageDraw.Draw(im).rounded_rectangle(box(rect), radius=sc(radius), fill=fill,
                                         outline=outline, width=sc(width))


def line(im, points, fill, width=1, joint="curve"):
    ImageDraw.Draw(im).line(pts(points), fill=fill, width=sc(width), joint=joint)


def bezier(p0, p1, p2, p3, n=100):
    out = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        out.append((u**3*p0[0] + 3*u*u*t*p1[0] + 3*u*t*t*p2[0] + t**3*p3[0],
                    u**3*p0[1] + 3*u*u*t*p1[1] + 3*u*t*t*p2[1] + t**3*p3[1]))
    return out


def glow_line(im, points, color=(40, 239, 224), width=4):
    for blur, alpha, mul in ((24, 70, 5), (10, 120, 3), (3, 210, 1)):
        g = layer()
        line(g, points, (*color, alpha), width * mul)
        if blur:
            g = g.filter(ImageFilter.GaussianBlur(sc(blur)))
        im.alpha_composite(g)
    line(im, points, (*color, 255), width)
    line(im, points, (210, 255, 250, 220), max(1, width / 3))


def gradient_text(im, xy, value, size, top, bottom, kind="bold"):
    f = font(size, kind)
    probe = ImageDraw.Draw(im)
    bounds = probe.textbbox((sc(xy[0]), sc(xy[1])), value, font=f, anchor="la")
    mask = Image.new("L", im.size, 0)
    md = ImageDraw.Draw(mask)
    md.text((sc(xy[0]), sc(xy[1])), value, font=f, fill=255, anchor="la")
    glow = Image.new("RGBA", im.size, (0, 0, 0, 0))
    glow.putalpha(mask.filter(ImageFilter.GaussianBlur(sc(18))))
    tint = Image.new("RGBA", im.size, (*top, 0))
    tint.putalpha(glow.getchannel("A").point(lambda p: int(p * 0.36)))
    im.alpha_composite(tint)
    grad = Image.new("RGBA", im.size)
    gd = ImageDraw.Draw(grad)
    y0, y1 = bounds[1], max(bounds[1] + 1, bounds[3])
    for y in range(y0, y1 + 1):
        t = (y - y0) / (y1 - y0)
        c = tuple(int(top[i] * (1-t) + bottom[i] * t) for i in range(3)) + (255,)
        gd.line([(bounds[0], y), (bounds[2], y)], fill=c, width=1)
    grad.putalpha(mask)
    im.alpha_composite(grad)


def radial_glow(base, center, radius, color, opacity):
    r = sc(radius)
    mask = Image.radial_gradient("L").resize((r * 2, r * 2), Image.Resampling.BICUBIC)
    mask = ImageOps.invert(mask).point(lambda p: int(p * opacity / 255))
    glow = Image.new("RGBA", (r * 2, r * 2), (*color, 0))
    glow.putalpha(mask)
    base.alpha_composite(glow, (sc(center[0]) - r, sc(center[1]) - r))


# Background: deep navy with two restrained neon light sources.
im = Image.new("RGBA", (W*S, H*S), (3, 8, 18, 255))
bg = ImageDraw.Draw(im)
for y in range(H*S):
    t = y / (H*S - 1)
    c = (int(7*(1-t)+2*t), int(20*(1-t)+7*t), int(37*(1-t)+15*t), 255)
    bg.line([(0, y), (W*S, y)], fill=c)
radial_glow(im, (910, 490), 660, (0, 109, 184), 105)
radial_glow(im, (80, 1130), 600, (0, 166, 145), 64)
radial_glow(im, (600, 1740), 620, (17, 65, 126), 48)

# Fine stars / dust.
dust = layer()
dd = ImageDraw.Draw(dust)
for _ in range(135):
    x, y = random.randrange(sc(W)), random.randrange(sc(H))
    r = random.choice((1, 1, 1, 2, 2, 3))
    a = random.randrange(18, 75)
    dd.ellipse((x-r, y-r, x+r, y+r), fill=(108, 207, 239, a))
im.alpha_composite(dust)

# Technical grid and circuit traces.
grid = layer()
for x in range(0, W+1, 90):
    line(grid, [(x, 640), (x, 1810)], (45, 137, 176, 18), 1)
for y in range(680, 1810, 80):
    line(grid, [(0, y), (W, y)], (45, 137, 176, 16), 1)
for side in (0, 1):
    sx = 28 if side == 0 else W-28
    direction = 1 if side == 0 else -1
    for j in range(8):
        y = 640 + j * 112
        p = [(sx, y), (sx+direction*(36+j*4), y),
             (sx+direction*(68+j*4), y+32), (sx+direction*(120+j*3), y+32)]
        line(grid, p, (36, 211, 202, 48), 1)
        x, y2 = p[-1]
        ImageDraw.Draw(grid).ellipse(box((x-3, y2-3, x+3, y2+3)), fill=(70, 240, 224, 75))
im.alpha_composite(grid)

# Header label.
rounded(im, (58, 58, 426, 116), 28, (10, 31, 51, 220), (48, 216, 210, 155), 1)
ImageDraw.Draw(im).ellipse(box((79, 79, 91, 91)), fill=(62, 247, 211, 255))
text(im, (106, 86), "OPENWRT · 光猫刷机图鉴", 24, (199, 237, 243, 255), "bold", "lm")
text(im, (1020, 87), "VOL.01", 20, (116, 164, 185, 220), "mono-bold", "rm")

# Main title.
text(im, (57, 160), "运营商光猫", 112, (242, 249, 252, 255), "bold")
gradient_text(im, (51, 285), "也能刷？", 178, (91, 255, 222), (28, 178, 255))
rounded(im, (61, 519, 448, 586), 13, (13, 44, 62, 230), (47, 211, 207, 130), 1)
text(im, (83, 551), "5 大可刷机 SoC", 42, (232, 251, 252, 255), "bold", "lm")
text(im, (63, 623), "OPENWRT  /  IMMORTALWRT  /  PONWRT", 22,
     (122, 181, 199, 255), "mono-bold")

# Huge quiet background number.
text(im, (1020, 680), "05", 285, (21, 72, 96, 90), "latin-bold", "ra")
text(im, (1015, 954), "PON SoC", 26, (50, 131, 153, 100), "mono-bold", "ra")

# Optical fiber behind the modem.
fiber = bezier((-30, 1110), (145, 1050), (32, 800), (264, 785))
glow_line(im, fiber, (42, 239, 190), 5)
# SC/APC-style connector at left.
conn = layer()
rounded(conn, (55, 919, 155, 981), 10, (19, 112, 74, 255), (87, 255, 173, 220), 2)
rounded(conn, (75, 904, 137, 930), 5, (54, 199, 119, 255), (140, 255, 193, 180), 1)
rounded(conn, (145, 933, 190, 967), 5, (167, 190, 185, 255), (218, 255, 242, 170), 1)
text(conn, (103, 952), "SC", 21, (225, 255, 237, 255), "latin-bold", "mm")
im.alpha_composite(conn)

# Device shadow and ambient glow.
shadow = layer()
rounded(shadow, (150, 840, 885, 1180), 58, (0, 0, 0, 210))
shadow = shadow.filter(ImageFilter.GaussianBlur(sc(48)))
im.alpha_composite(shadow)
radial_glow(im, (540, 1000), 420, (30, 224, 202), 28)

# Three-quarter optical network terminal.
device = layer()
d = ImageDraw.Draw(device)
# Right side.
d.polygon(pts([(790, 804), (874, 730), (874, 1045), (790, 1130)]),
          fill=(115, 139, 150, 255))
d.polygon(pts([(811, 827), (851, 790), (851, 1026), (811, 1068)]),
          fill=(74, 99, 112, 255))
# Top panel.
d.polygon(pts([(229, 724), (874, 724), (790, 804), (157, 804)]),
          fill=(228, 239, 241, 255))
d.polygon(pts([(245, 740), (837, 740), (784, 787), (190, 787)]),
          fill=(198, 218, 224, 255))
# Front panel.
rounded(device, (157, 790, 794, 1130), 30, (211, 227, 232, 255), (241, 253, 255, 255), 2)
# Front subtle lower band.
rounded(device, (178, 1001, 774, 1108), 18, (184, 206, 214, 255))
# Front accent.
rounded(device, (189, 824, 201, 956), 6, (29, 209, 185, 255))
text(device, (230, 851), "OPENWRT", 48, (11, 42, 61, 255), "latin-bold")
text(device, (233, 915), "OPTICAL NETWORK TERMINAL", 17, (57, 91, 106, 255), "mono-bold")
rounded(device, (623, 838, 752, 902), 12, (8, 49, 62, 255))
centered(device, 687, 870, "2.5G", 33, (91, 255, 211, 255), "latin-bold")
text(device, (688, 927), "10G PON", 18, (52, 92, 104, 255), "mono-bold", "ma")
# Status LEDs.
led_names = ["PON", "LOS", "LAN", "WiFi"]
for i, name in enumerate(led_names):
    x = 246 + i * 102
    color = (55, 244, 174, 255) if name != "LOS" else (93, 125, 133, 255)
    if name != "LOS":
        gl = layer()
        ImageDraw.Draw(gl).ellipse(box((x-12, 963-12, x+12, 963+12)), fill=(46, 255, 181, 100))
        device.alpha_composite(gl.filter(ImageFilter.GaussianBlur(sc(12))))
    ImageDraw.Draw(device).ellipse(box((x-6, 957, x+6, 969)), fill=color)
    centered(device, x, 985, name, 14, (54, 83, 94, 255), "latin-bold")
# Ethernet-port details.
for i in range(4):
    x = 511 + i * 57
    rounded(device, (x, 1027, x+43, 1076), 4, (42, 62, 70, 255), (117, 148, 157, 255), 1)
    rounded(device, (x+6, 1035, x+37, 1068), 2, (17, 30, 37, 255))
    for p in range(4):
        line(device, [(x+9+p*7, 1038), (x+9+p*7, 1046)], (195, 172, 83, 255), 1)
text(device, (229, 1055), "FULL CONE  /  NPU  /  XG-PON", 16, (56, 87, 98, 255), "mono-bold", "lm")
# Top label and vents.
text(device, (518, 762), "10G  OPTICAL  ACCESS", 18, (67, 103, 116, 255), "mono-bold", "mm")
for i in range(12):
    line(device, [(650+i*10, 752), (638+i*10, 770)], (143, 169, 178, 180), 2)
im.alpha_composite(device)

# Floating specification pills.
for rect, label, accent in [((58, 1186, 262, 1244), "10G PON", (54, 237, 206)),
                            ((818, 1186, 1022, 1244), "2.5G LAN", (65, 188, 255))]:
    rounded(im, rect, 29, (8, 30, 45, 235), (*accent, 140), 1)
    centered(im, (rect[0]+rect[2])/2, (rect[1]+rect[3])/2, label, 23, (*accent, 255), "mono-bold")

# Section label.
text(im, (57, 1300), "五款主流可刷机芯片", 28, (211, 237, 242, 255), "bold")
text(im, (1022, 1308), "AIROHA / REALTEK / ZTE", 16, (83, 145, 165, 255), "mono-bold", "ra")

# Five SoC cards.
chips = [
    ("AIROHA", "AN7581", (47, 231, 204)),
    ("AIROHA", "AN7583", (47, 231, 204)),
    ("REALTEK", "RTL9617C", (63, 186, 255)),
    ("ZTE", "ZX279132", (118, 145, 255)),
    ("ZTE", "ZX279133", (118, 145, 255)),
]
card_w, gap, x0 = 182, 14, 55
for i, (vendor, soc, accent) in enumerate(chips):
    x = x0 + i * (card_w + gap)
    y = 1350
    rounded(im, (x, y, x+card_w, y+244), 18, (7, 25, 40, 236), (*accent, 105), 1)
    text(im, (x+15, y+20), f"0{i+1}", 14, (*accent, 190), "mono-bold")
    centered(im, x+card_w-15, y+20, vendor, 12, (137, 174, 188, 255), "mono-bold", anchor="ma") if False else None
    # Mini chip package and pins.
    cx = x + card_w/2
    cy = y + 91
    for p in range(5):
        off = -30 + p*15
        line(im, [(cx-47, cy+off), (cx-35, cy+off)], (*accent, 180), 3)
        line(im, [(cx+35, cy+off), (cx+47, cy+off)], (*accent, 180), 3)
        line(im, [(cx+off, cy-47), (cx+off, cy-35)], (*accent, 180), 3)
        line(im, [(cx+off, cy+35), (cx+off, cy+47)], (*accent, 180), 3)
    rounded(im, (cx-37, cy-37, cx+37, cy+37), 8, (15, 43, 57, 255), (*accent, 230), 2)
    rounded(im, (cx-26, cy-26, cx+26, cy+26), 5, (7, 23, 34, 255), (*accent, 80), 1)
    centered(im, cx, cy, "SoC", 20, (*accent, 255), "latin-bold")
    centered(im, cx, y+165, soc, 24 if len(soc) > 8 else 26, (238, 249, 252, 255), "mono-bold")
    centered(im, cx, y+207, vendor, 15, (*accent, 235), "mono-bold")

# Representative devices: supplementary, deliberately smaller than the SoC list.
text(im, (57, 1650), "代表机型", 25, (78, 236, 210, 255), "bold")
text(im, (194, 1652), "HG5585F · XG-040G-MD/MF · TYFZA1", 24,
     (189, 216, 226, 255), "latin")
text(im, (194, 1697), "G7615 · F7615MV30 · SK-D840N", 24,
     (189, 216, 226, 255), "latin")

# Footer checklist and accuracy warning.
rounded(im, (54, 1773, 1026, 1839), 15, (11, 39, 53, 235), (45, 186, 181, 95), 1)
centered(im, 540, 1792, "刷之前：查机型  ·  备份校准  ·  核对分区", 28,
         (224, 244, 246, 255), "bold")
centered(im, 540, 1874, "同 SoC ≠ 通刷｜固件、分区与板级数据必须匹配", 22,
         (117, 157, 174, 255), "cjk")

# Export a 1080x1920 upload version and a 2160x3840 archival PNG.
im = im.convert("RGB")
large_path = OUT / "2026-12-10-ont-soc-poster-2160x3840.png"
im.save(large_path, optimize=True)
small = im.resize((W, H), Image.Resampling.LANCZOS)
png_path = OUT / "2026-12-10-ont-soc-poster-1080x1920.png"
jpg_path = OUT / "2026-12-10-ont-soc-poster-1080x1920.jpg"
small.save(png_path, optimize=True)
small.save(jpg_path, quality=95, subsampling=0, optimize=True)
print(large_path)
print(png_path)
print(jpg_path)
