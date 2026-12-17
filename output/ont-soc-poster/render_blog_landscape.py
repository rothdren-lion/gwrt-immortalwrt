#!/usr/bin/env python3
"""Render landscape images for the blog: a cover and one SoC×model map."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageOps
import json, random

ROOT = Path(__file__).resolve().parent
SOCS = json.loads((ROOT / "series_data.json").read_text())["socs"]
HW = json.loads((ROOT / "hardware_data.json").read_text())["socs"]
for s in SOCS:
    s.update({k: HW[s["slug"]][k] for k in ("engine", "offload", "dpi", "capability_note")})
    for m in s["models"]:
        m["hardware"] = HW[s["slug"]]["models"][m["name"]]

CJK = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
CJK_BOLD = "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc"
LATIN_BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
MONO_BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf"


def font(size, kind="cjk"):
    path = {"cjk": CJK, "bold": CJK_BOLD, "latin-bold": LATIN_BOLD, "mono-bold": MONO_BOLD}[kind]
    kw = {"index": 2} if kind in ("cjk", "bold") else {}
    return ImageFont.truetype(path, size, **kw)


def text(im, xy, value, size, fill, kind="cjk", anchor="la", max_w=None, min_size=10):
    probe = ImageDraw.Draw(im)
    while max_w and size > min_size and probe.textlength(value, font=font(size, kind)) > max_w:
        size -= 1
    probe.text(xy, value, font=font(size, kind), fill=fill, anchor=anchor)
    return size


def rounded(im, rect, radius, fill, outline=None, width=1):
    ImageDraw.Draw(im).rounded_rectangle(rect, radius=radius, fill=fill, outline=outline, width=width)


def rgba(c, a=255):
    return tuple(c[:3]) + (a,)


def background(W, H, seed=7):
    random.seed(seed)
    im = Image.new("RGBA", (W, H), (3, 8, 18, 255))
    d = ImageDraw.Draw(im)
    for y in range(H):
        t = y / max(1, H - 1)
        d.line([(0, y), (W, y)],
               fill=(int(8 * (1 - t) + 2 * t), int(22 * (1 - t) + 8 * t), int(40 * (1 - t) + 17 * t), 255))
    for cx, cy, r, color, op in ((W * .78, H * .18, int(H * .78), (0, 118, 176), 96),
                                 (W * .08, H * .82, int(H * .70), (0, 168, 148), 46),
                                 (W * .55, H * 1.02, int(H * .55), (26, 70, 132), 42)):
        m = Image.radial_gradient("L").resize((r * 2, r * 2), Image.Resampling.BICUBIC)
        m = ImageOps.invert(m).point(lambda p: int(p * op / 255))
        g = Image.new("RGBA", (r * 2, r * 2), rgba(color, 0))
        g.putalpha(m)
        im.alpha_composite(g, (int(cx - r), int(cy - r)))
    grid = Image.new("RGBA", im.size, (0, 0, 0, 0))
    gd = ImageDraw.Draw(grid)
    for x in range(0, W, 80):
        gd.line([(x, 0), (x, H)], fill=(48, 138, 175, 14))
    for y in range(0, H, 80):
        gd.line([(0, y), (W, y)], fill=(48, 138, 175, 12))
    for _ in range(120):
        x, y = random.randrange(W), random.randrange(H)
        r = random.choice([0.6, 0.8, 1.0, 1.4])
        gd.ellipse((x - r, y - r, x + r, y + r), fill=(110, 205, 230, random.randrange(18, 66)))
    im.alpha_composite(grid)
    return im


FILL_CARD = (7, 25, 40, 240)


def chip(im, cx, cy, size, label, accent):
    pins = 6
    for i in range(pins):
        off = (i - (pins - 1) / 2) * size / (pins + .4)
        half, ext = size * .5, size * .64
        ImageDraw.Draw(im).line([(cx - ext, cy + off), (cx - half, cy + off)], fill=rgba(accent, 170), width=2)
        ImageDraw.Draw(im).line([(cx + half, cy + off), (cx + ext, cy + off)], fill=rgba(accent, 170), width=2)
        ImageDraw.Draw(im).line([(cx + off, cy - ext), (cx + off, cy - half)], fill=rgba(accent, 170), width=2)
        ImageDraw.Draw(im).line([(cx + off, cy + half), (cx + off, cy + ext)], fill=rgba(accent, 170), width=2)
    rounded(im, (cx - size / 2, cy - size / 2, cx + size / 2, cy + size / 2), int(size * .14),
            (14, 42, 57, 255), rgba(accent, 235), 2)
    text(im, (cx, cy), label, int(size * .2), (238, 250, 252, 255), "mono-bold", "mm", size * .84)


def wifi_colors(wifi):
    if "7" in wifi:
        return (181, 137, 255)
    if wifi.startswith("无"):
        return (118, 144, 158)
    return (70, 226, 178)


def soc_card(im, rect, soc, cols):
    x0, y0, x1, y1 = rect
    a = soc["color"]
    width = x1 - x0
    rounded(im, rect, 18, FILL_CARD, rgba(a, 110), 1)
    pad = 20
    badge_w = 148 if width >= 430 else 108
    badge_h = 84 if width >= 430 else 66
    name_max = width - 2 * pad - badge_w - 12
    text(im, (x0 + pad, y0 + 16), soc["name"], 34, (240, 250, 252, 255), "mono-bold", max_w=name_max)
    text(im, (x0 + pad, y0 + 58), soc["vendor"], 13, rgba(a, 255), "mono-bold", max_w=width - 2 * pad)
    text(im, (x0 + pad, y0 + 80), soc["cpu"], 16, (176, 202, 214, 255), "cjk", max_w=width - 2 * pad)
    text(im, (x0 + pad, y0 + 103), soc["engine"], 16, rgba(a, 255), "cjk", max_w=width - 2 * pad)

    score = soc["coremark"]
    has_digit = any(c.isdigit() for c in score)
    rounded(im, (x1 - pad - badge_w, y0 + 14, x1 - pad, y0 + 14 + badge_h), 11, (5, 21, 33, 255), rgba(a, 90), 1)
    cx_badge = x1 - pad - badge_w / 2
    text(im, (cx_badge, y0 + 24), "CoreMark", 11, rgba(a, 235), "mono-bold", "ma")
    text(im, (cx_badge, y0 + 42), score, 28 if has_digit else 22,
         (240, 250, 252, 255), "latin-bold" if has_digit else "bold", "ma", badge_w - 14)

    n = len(soc["models"])
    rows = (n + cols - 1) // cols
    top = y0 + 138
    bottom = y1 - 16
    row_h = min(88, (bottom - top) / max(1, rows))
    gap = 14
    cell_w = (width - 2 * pad - (cols - 1) * gap) / cols
    for i, m in enumerate(soc["models"]):
        col, row = i // rows, i % rows
        cx = x0 + pad + col * (cell_w + gap)
        cy = top + row * row_h
        ImageDraw.Draw(im).ellipse((cx, cy + 9, cx + 7, cy + 16), fill=rgba(a, 210))
        text(im, (cx + 17, cy), m["name"], 21, (223, 238, 245, 255), "latin-bold", max_w=cell_w - 17)
        hw = m["hardware"]
        net_txt = hw["network"]
        wifi_txt = hw["wifi"]
        nf, wf = font(12, "mono-bold"), font(12, "bold")
        probe = ImageDraw.Draw(im)
        nw = probe.textlength(net_txt, font=nf)
        text(im, (cx + 18, cy + 27), net_txt, 12, (96, 196, 232, 250), "mono-bold")
        text(im, (cx + 18 + nw, cy + 27), " · " + wifi_txt, 12, rgba(wifi_colors(wifi_txt), 250), "bold")

    used = top + rows * row_h
    if y1 - used > 54:
        note = soc["offload"] + "｜" + soc["dpi"]
        text(im, (x0 + pad, used + 14), note, 15, (122, 165, 182, 255), "cjk", max_w=width - 2 * pad)


def summary_landscape():
    W, H = 1920, 1200
    im = background(W, H)
    rounded(im, (48, 40, 470, 96), 26, (9, 31, 49, 228), (47, 220, 207, 130), 1)
    ImageDraw.Draw(im).ellipse((68, 62, 80, 74), fill=(60, 244, 211, 255))
    text(im, (94, 68), "OPENWRT · 光猫刷机图鉴", 22, (202, 236, 242, 255), "bold", "lm")
    text(im, (48, 112), "光猫也能刷 OpenWrt？", 60, (243, 250, 253, 255), "bold", max_w=980)
    text(im, (50, 190), "5 个 SoC · 27 款去重机型 · 2.5G / Wi-Fi / NPU·PPE·PE / DPI", 25,
         (110, 226, 211, 255), "bold", max_w=1100)
    text(im, (W - 52, 56), "数码罗记 · godsun.pro", 20, (128, 170, 190, 255), "cjk", "ra")
    text(im, (W - 52, 88), "DTS 适配 ≠ 功能全部验证", 17, (92, 137, 156, 255), "cjk", "ra")
    text(im, (W - 52, 118), "同 SoC ≠ 通刷", 17, (92, 137, 156, 255), "cjk", "ra")

    soc_card(im, (48, 246, 1140, 706), SOCS[0], cols=3)     # AN7581, 9 models
    soc_card(im, (1160, 246, 1462, 706), SOCS[1], cols=1)   # AN7583
    soc_card(im, (1482, 246, 1872, 706), SOCS[2], cols=1)   # RTL9617C

    soc_card(im, (48, 726, 388, 1148), SOCS[3], cols=1)     # ZX279132
    soc_card(im, (408, 726, 1872, 1148), SOCS[4], cols=3)   # ZX279133, 13 models

    text(im, (50, 1162),
         "2.5G / Wi-Fi 按 DTS 与项目支持表所列板载硬件整理；带 * 的机型仅部分硬件版本有 2.5G。",
         18, (104, 148, 168, 255), "cjk", max_w=1820)
    return im


def cover_landscape():
    W, H = 1600, 900
    im = background(W, H, seed=11)
    rounded(im, (46, 42, 466, 98), 26, (9, 31, 49, 228), (47, 220, 207, 130), 1)
    ImageDraw.Draw(im).ellipse((66, 64, 78, 76), fill=(60, 244, 211, 255))
    text(im, (92, 70), "OPENWRT · 光猫刷机图鉴", 21, (202, 236, 242, 255), "bold", "lm")
    text(im, (44, 132), "光猫也能刷", 74, (243, 250, 253, 255), "bold")
    text(im, (44, 220), "OpenWrt？", 92, (74, 246, 218, 255), "mono-bold")
    text(im, (46, 344), "5 个 SoC 家族 · 27 款去重机型 · 一次看懂", 30, (170, 226, 233, 255), "bold")
    rounded(im, (46, 400, 360, 454), 14, (13, 44, 62, 235), (47, 211, 207, 120), 1)
    text(im, (66, 414), "AN7581 ≈15000 · RTL9617C ≈14000", 20, (232, 251, 252, 255), "mono-bold")
    text(im, (46, 700), "数码罗记 · godsun.pro", 22, (128, 172, 190, 255), "cjk")
    text(im, (46, 740), "刷机前核对机型、分区与校准数据备份", 19, (98, 143, 162, 255), "cjk")

    chips = [("AN7581", (47, 231, 204)), ("AN7583", (47, 231, 204)), ("RTL9617C", (63, 186, 255)),
             ("ZX279132", (118, 145, 255)), ("ZX279133", (118, 145, 255))]
    for i, (label, color) in enumerate(chips):
        cx = 1130 if i % 2 == 0 else 1370
        cy = 240 + (i // 2) * 200
        chip(im, cx, cy, 132, label, color)
    return im


if __name__ == "__main__":
    a = summary_landscape().convert("RGB")
    b = cover_landscape().convert("RGB")
    pa = ROOT / "blog-soc-models-1920x1200.png"
    pb = ROOT / "blog-cover-1600x900.png"
    a.save(pa, optimize=True)
    b.save(pb, optimize=True)
    print(pa, a.size)
    print(pb, b.size)
