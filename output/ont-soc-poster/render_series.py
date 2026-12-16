#!/usr/bin/env python3
"""Render the SoC/model summary and five individual SoC posters."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageOps
import json, math, random, zipfile

ROOT = Path(__file__).resolve().parent
OUT = ROOT / "series"
OUT.mkdir(exist_ok=True)
DATA = json.loads((ROOT / "series_data.json").read_text())
SOCS = DATA["socs"]
HARDWARE = json.loads((ROOT / "hardware_data.json").read_text())["socs"]
for _soc in SOCS:
    _hw = HARDWARE[_soc["slug"]]
    for _key in ("engine", "offload", "dpi", "capability_note"):
        _soc[_key] = _hw[_key]
    for _model in _soc["models"]:
        _model["hardware"] = _hw["models"][_model["name"]]
S = 2
W, H = 1080, 1920

CJK = "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
CJK_BOLD = "/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc"
LATIN = "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
LATIN_BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"
MONO = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
MONO_BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf"


def sc(v): return int(round(v*S))
def box(v): return tuple(sc(x) for x in v)
def pts(v): return [(sc(x), sc(y)) for x,y in v]
def rgba(c, a=255): return tuple(c[:3]) + (a,)


def font(size, kind="cjk"):
    path = {"cjk":CJK, "bold":CJK_BOLD, "latin":LATIN, "latin-bold":LATIN_BOLD,
            "mono":MONO, "mono-bold":MONO_BOLD}[kind]
    kw = {"index":2} if kind in ("cjk", "bold") else {}
    return ImageFont.truetype(path, sc(size), **kw)


def text(im, xy, value, size, fill, kind="cjk", anchor="la", max_width=None):
    if max_width:
        probe = ImageDraw.Draw(im)
        while size > 10 and probe.textlength(value, font=font(size, kind)) > sc(max_width):
            size -= 1
    ImageDraw.Draw(im).text((sc(xy[0]),sc(xy[1])), value, font=font(size,kind),
                            fill=fill, anchor=anchor)
    return size


def center(im, xy, value, size, fill, kind="cjk", max_width=None):
    return text(im, xy, value, size, fill, kind, "mm", max_width)


def rounded(im, rect, radius, fill, outline=None, width=1):
    ImageDraw.Draw(im).rounded_rectangle(box(rect), radius=sc(radius), fill=fill,
                                         outline=outline, width=sc(width))


def line(im, points, fill, width=1):
    ImageDraw.Draw(im).line(pts(points), fill=fill, width=sc(width), joint="curve")


def radial(im, center_xy, radius, color, opacity):
    r=sc(radius)
    mask=Image.radial_gradient("L").resize((2*r,2*r),Image.Resampling.BICUBIC)
    mask=ImageOps.invert(mask).point(lambda p:int(p*opacity/255))
    g=Image.new("RGBA",(2*r,2*r),rgba(color,0)); g.putalpha(mask)
    im.alpha_composite(g,(sc(center_xy[0])-r,sc(center_xy[1])-r))


def background(seed=1, accent=(47,231,204)):
    random.seed(seed)
    im=Image.new("RGBA",(W*S,H*S),(3,8,18,255))
    d=ImageDraw.Draw(im)
    for y in range(H*S):
        t=y/(H*S-1)
        d.line([(0,y),(W*S,y)],fill=(int(7*(1-t)+2*t),int(20*(1-t)+7*t),int(37*(1-t)+15*t),255))
    radial(im,(930,400),700,(0,105,174),100)
    radial(im,(80,1300),660,accent,40)
    radial(im,(900,1750),540,(32,65,132),45)
    grid=Image.new("RGBA",im.size,(0,0,0,0))
    for x in range(0,W+1,90): line(grid,[(x,300),(x,1800)],(48,138,175,15),1)
    for y in range(340,1800,80): line(grid,[(0,y),(W,y)],(48,138,175,14),1)
    for _ in range(90):
        x,y=random.randrange(W),random.randrange(H)
        r=random.choice([0.5,0.7,1,1.2])
        ImageDraw.Draw(grid).ellipse(box((x-r,y-r,x+r,y+r)),fill=(105,205,230,random.randrange(20,70)))
    im.alpha_composite(grid)
    return im


def header(im, section, page):
    rounded(im,(55,54,390,110),28,(9,31,49,225),(47,220,207,130),1)
    ImageDraw.Draw(im).ellipse(box((75,76,87,88)),fill=(60,244,211,255))
    text(im,(102,82),section,22,(202,236,242,255),"bold","lm")
    text(im,(1023,82),page,18,(113,161,181,255),"mono-bold","rm")


def footer(im, left="同 SoC ≠ 通刷｜必须匹配机型、分区与板级数据", second=None):
    line(im,[(55,1782),(1025,1782)],(53,160,171,70),1)
    center(im,(540,1824),left,23,(160,194,205,255),"cjk",920)
    center(im,(540,1870),second or "DTS 适配 ≠ 所有功能均已实机验证｜刷机前先备份校准数据",19,
           (94,137,155,255),"cjk",950)


def chip_icon(im, cx, cy, size, label, accent):
    # Soft glow behind package.
    g=Image.new("RGBA",im.size,(0,0,0,0))
    rounded(g,(cx-size/2,cy-size/2,cx+size/2,cy+size/2),22,rgba(accent,100))
    im.alpha_composite(g.filter(ImageFilter.GaussianBlur(sc(35))))
    pin=max(2,size/55)
    for i in range(7):
        off=(i-3)*size/8.5
        line(im,[(cx-size*.64,cy+off),(cx-size*.48,cy+off)],rgba(accent,190),pin)
        line(im,[(cx+size*.48,cy+off),(cx+size*.64,cy+off)],rgba(accent,190),pin)
        line(im,[(cx+off,cy-size*.64),(cx+off,cy-size*.48)],rgba(accent,190),pin)
        line(im,[(cx+off,cy+size*.48),(cx+off,cy+size*.64)],rgba(accent,190),pin)
    rounded(im,(cx-size/2,cy-size/2,cx+size/2,cy+size/2),20,(14,42,57,255),rgba(accent,235),2)
    rounded(im,(cx-size*.39,cy-size*.39,cx+size*.39,cy+size*.39),13,(5,21,33,255),rgba(accent,90),1)
    center(im,(cx,cy-8),label,31 if len(label)<8 else 26,(238,250,252,255),"mono-bold",size*.72)
    center(im,(cx,cy+39),"PON SoC",16,rgba(accent,240),"mono-bold",size*.7)


def model_count(n): return f"{n} 款 DTS 机型"


def summary():
    total=sum(len(s["models"]) for s in SOCS)
    im=background(7581)
    header(im,"OPENWRT · 光猫刷机图鉴","SERIES 02")
    text(im,(54,151),"SoC × 机型总表",76,(241,249,252,255),"bold")
    text(im,(58,260),f"{total} 款光猫 / ONU · DTS 去重清单",29,(91,232,213,255),"bold")
    text(im,(1022,267),"同一物理机型的镜像变体已合并",18,(104,151,170,255),"cjk","ra")

    # AN7581: nine models, two columns.
    s=SOCS[0]; a=s["color"]
    rounded(im,(54,330,1026,797),22,(6,24,39,238),rgba(a,110),1)
    text(im,(78,363),"AIROHA  AN7581",33,(237,250,250,255),"mono-bold")
    text(im,(1000,370),model_count(len(s["models"])),19,rgba(a,255),"bold","ra")
    for i,m in enumerate(s["models"]):
        col=i//5; row=i%5
        x=82+col*474; y=443+row*63
        ImageDraw.Draw(im).ellipse(box((x,y+9,x+8,y+17)),fill=rgba(a,230))
        text(im,(x+23,y),m["name"],27,(211,232,238,255),"latin-bold",max_width=420)
    center(im,(540,761),"HG5585F 含 CT/CU；XG-040G-MD 含原厂/UBI 等变体",18,(100,151,168,255),"cjk",900)

    # Three compact SoC cards.
    small=[SOCS[1],SOCS[2],SOCS[3]]
    for j,s in enumerate(small):
        x=54+j*328; a=s["color"]
        rounded(im,(x,827,x+310,1079),20,(6,24,39,238),rgba(a,110),1)
        text(im,(x+20,854),s["name"],29,(239,249,252,255),"mono-bold",max_width=270)
        text(im,(x+20,898),s["vendor"],13,rgba(a,255),"mono-bold",max_width=270)
        for i,m in enumerate(s["models"]):
            y=945+i*42
            ImageDraw.Draw(im).ellipse(box((x+21,y+8,x+28,y+15)),fill=rgba(a,220))
            text(im,(x+40,y),m["name"],22,(205,226,234,255),"latin-bold",max_width=245)

    # ZX279133: thirteen models, two columns.
    s=SOCS[4]; a=s["color"]
    rounded(im,(54,1110,1026,1744),22,(6,24,39,238),rgba(a,110),1)
    text(im,(78,1143),"ZTE  ZX279133",33,(239,247,255,255),"mono-bold")
    text(im,(1000,1150),model_count(len(s["models"])),19,rgba(a,255),"bold","ra")
    for i,m in enumerate(s["models"]):
        col=i//7; row=i%7
        x=82+col*474; y=1223+row*66
        ImageDraw.Draw(im).ellipse(box((x,y+9,x+8,y+17)),fill=rgba(a,230))
        text(im,(x+23,y),m["name"],26,(211,228,240,255),"latin-bold",max_width=420)
    center(im,(540,1710),"另含独立适配项目中的 F7615MV30；SR1010 等纯路由器未列入",17,
           (101,139,169,255),"cjk",900)
    footer(im)
    return im


def spec_card(im, rect, label, value, accent):
    rounded(im,rect,15,(8,29,44,235),rgba(accent,75),1)
    x=rect[0]+18; y=rect[1]
    text(im,(x,y+12),label,15,(105,153,172,255),"cjk")
    text(im,(x,y+40),value,22,(224,241,246,255),"bold",max_width=rect[2]-rect[0]-36)


def badge(im, right, y, label, accent, kind="normal"):
    colors = {
        "normal": (accent, 13, "mono-bold"),
        "wifi": ((70, 226, 178), 13, "latin-bold"),
        "wifi7": ((181, 137, 255), 13, "latin-bold"),
        "none": ((107, 133, 146), 12, "cjk"),
        "partial": ((255, 191, 91), 13, "mono-bold"),
    }
    color, size, fk = colors[kind]
    probe = ImageDraw.Draw(im)
    width = probe.textlength(label, font=font(size, fk)) / S + 18
    bg=tuple(int(8*0.82+c*0.18) for c in color)+(255,)
    rounded(im,(right-width,y,right,y+23),11,bg,(*color,150),1)
    center(im,(right-width/2,y+11.5),label,size,(*color,255),fk,width-8)
    return width


def model_badges(im, m, right, y):
    hw = m["hardware"]
    wifi = hw["wifi"]
    wk = "wifi7" if "7" in wifi else ("none" if wifi.startswith("无") else "wifi")
    w = badge(im,right,y,wifi,(0,0,0),wk)
    network = hw["network"]
    nk = "partial" if "*" in network else "normal"
    badge(im,right-w-7,y,network,(65,194,232),nk)


def individual(s, index):
    a=s["color"]
    im=background(1000+index,a)
    header(im,"SoC FIELD GUIDE · 光猫 / ONU",f"0{index+2} / 06")
    text(im,(57,146),s["vendor"],23,rgba(a,255),"mono-bold")
    text(im,(53,189),s["name"],91,(241,249,252,255),"mono-bold",max_width=970)
    text(im,(58,307),"参数 · 跑分 · DTS 适配机型",28,(155,192,205,255),"bold")

    chip_icon(im,210,510,190,s["name"],a)
    rounded(im,(407,392,1025,658),24,(7,28,43,240),rgba(a,130),1)
    text(im,(438,424),"COREMARK 参考",21,rgba(a,255),"bold")
    has_score=any(c.isdigit() for c in s["coremark"])
    text(im,(432,463),s["coremark"],88 if has_score else 80,(242,252,252,255),
         "latin-bold" if has_score else "bold",max_width=550)
    text(im,(440,586),s["score_note"],23,(181,210,220,255),"cjk")
    text(im,(440,622),"约值 · 非统一编译 / 线程 / 频率横评",17,(99,146,166,255),"cjk")

    spec_card(im,(54,694,526,782),"CPU 架构",s["cpu"],a)
    spec_card(im,(554,694,1026,782),"DTS 频率",s["frequency"],a)
    spec_card(im,(54,793,526,881),"加速引擎",s["engine"],a)
    spec_card(im,(554,793,1026,881),"特殊硬件卸载",s["offload"],a)
    spec_card(im,(54,892,526,980),"DPI / 安全能力",s["dpi"],a)
    spec_card(im,(554,892,1026,980),"PON 能力",s["pon"].rstrip("*"),a)
    center(im,(540,1004),s["capability_note"],17,(105,157,176,255),"cjk",960)

    models=s["models"]
    text(im,(55,1035),"DTS 适配机型",30,(232,246,249,255),"bold")
    text(im,(1024,1042),model_count(len(models)),19,rgba(a,255),"bold","ra")
    text(im,(55,1076),"品牌 / 型号 + 板载 2.5G / Wi-Fi 硬件",16,(94,139,158,255),"cjk")

    n=len(models)
    cols=2 if n>4 else 1
    rows=math.ceil(n/cols)
    start=1110
    if rows>=7: card_h,gap=72,8
    elif rows>=5: card_h,gap=82,10
    else: card_h,gap=90,12
    col_w=474 if cols==2 else 970
    for i,m in enumerate(models):
        col=i//rows if cols==2 else 0
        row=i%rows if cols==2 else i
        x=55+col*(col_w+22); y=start+row*(card_h+gap)
        rounded(im,(x,y,x+col_w,y+card_h),14,(7,25,40,238),rgba(a,65),1)
        text(im,(x+15,y+13),f"{i+1:02d}",12,rgba(a,210),"mono-bold")
        vendor_size=12 if cols==2 else 15
        name_size=22 if cols==2 else 28
        text(im,(x+49,y+10),m["vendor"],vendor_size,(103,151,171,255),"cjk",max_width=col_w-260)
        text(im,(x+49,y+37),m["name"],name_size,(224,239,245,255),"latin-bold",max_width=col_w-67)
        model_badges(im,m,x+col_w-12,y+10)
    if s["slug"] == "rtl9617c":
        note="* TYFZA1 / PT1570 仅部分版本带 2.5G｜Wi-Fi 按板载硬件标注"
    elif s["slug"].startswith("zx"):
        note="† 板载无线但当前支持状态看项目｜DTS 适配不等于功能已验证"
    else:
        note="2.5G / Wi-Fi 按板载硬件整理｜具体固件支持状态以项目说明为准"
    footer(im,note)
    return im


def save(im, stem):
    rgb=im.convert("RGB").resize((W,H),Image.Resampling.LANCZOS)
    png=OUT/(stem+".png")
    rgb.save(png,optimize=True)
    return [png]


created=[]
created += save(summary(),"01-soc-model-summary")
for i,s in enumerate(SOCS):
    created += save(individual(s,i),f"0{i+2}-{s['slug']}-models")

# Contact sheet for quick review (not part of the six-poster sequence).
thumbs=[]
for p in created:
    with Image.open(p) as x: thumbs.append(x.resize((360,640),Image.Resampling.LANCZOS))
contact=Image.new("RGB",(1080,1280),(3,8,18))
for i,t in enumerate(thumbs): contact.paste(t,((i%3)*360,(i//3)*640))
contact_path=OUT/"00-series-contact-sheet.png"
contact.save(contact_path,optimize=True)

# Portable bundle with images, source data and notes.
zip_path=ROOT/"2026-12-10-ont-soc-series.zip"
with zipfile.ZipFile(zip_path,"w",zipfile.ZIP_DEFLATED) as z:
    for p in created: z.write(p,p.relative_to(ROOT))
    for name in ("series_data.json","hardware_data.json","series_sources.md"): 
        p=ROOT/name
        if p.exists(): z.write(p,p.name)
print(f"Total unique models: {sum(len(s['models']) for s in SOCS)}")
for p in created: print(p)
print(contact_path)
print(zip_path)
