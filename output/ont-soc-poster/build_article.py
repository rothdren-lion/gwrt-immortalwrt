#!/usr/bin/env python3
"""Build the WordPress article fragment and draft payload from the poster data."""
from pathlib import Path
from html import escape
import json

ROOT=Path(__file__).resolve().parent
SOCS=json.loads((ROOT/'series_data.json').read_text())['socs']
HW=json.loads((ROOT/'hardware_data.json').read_text())['socs']
UPLOAD='https://godsun.pro/wp-content/uploads/2026/12'
TITLE='光猫也能刷 OpenWrt？27 款机型一次看懂'
SLUG='openwrt-pon-soc-models-guide'
EXCERPT='汇总 AN7581、AN7583、RTL9617C、ZX279132、ZX279133 的社区适配机型、2.5G/Wi-Fi 硬件、NPU/PPE/PE、DPI 与 CoreMark 参考信息。'


def img(name,alt,hero=False,w=1920,h=1200):
    priority=' fetchpriority="high" loading="eager"' if hero else ' loading="lazy" decoding="async"'
    return f'''<figure class="ont-figure"><img src="{UPLOAD}/{name}" alt="{escape(alt)}" width="{w}" height="{h}"{priority}><figcaption>{escape(alt)}</figcaption></figure>'''


def table(headers,rows,label):
    h=''.join(f'<th scope="col">{escape(x)}</th>' for x in headers)
    body=[]
    for row in rows:
        cells=[]
        for i,v in enumerate(row):
            tag='th' if i==0 else 'td'
            scope=' scope="row"' if i==0 else ''
            data='' if i==0 else f' data-label="{escape(headers[i])}"'
            cells.append(f'<{tag}{scope}{data}>{v}</{tag}>')
        body.append('<tr>'+''.join(cells)+'</tr>')
    return f'''<div class="ont-table-wrap" tabindex="0" role="region" aria-label="{escape(label)}"><table><caption>{escape(label)}</caption><thead><tr>{h}</tr></thead><tbody>{''.join(body)}</tbody></table></div>'''

summary_rows=[]
for s in SOCS:
    h=HW[s['slug']]
    summary_rows.append([
        f'<strong>{s["name"]}</strong>',escape(s['cpu']),escape(h['engine']+'；'+h['offload']),
        escape(h['dpi']),f'<strong>{escape(s["coremark"])}</strong>'
    ])

parts=[f'''<!-- {TITLE} -->
<style>
.ont-guide{{--ink:#14263a;--muted:#526b7d;--line:#dce7ed;--paper:#f4f8fb;color:var(--ink);background:var(--paper);border-radius:20px;padding:clamp(14px,3vw,30px);line-height:1.8;overflow-wrap:anywhere}}
.ont-guide *{{box-sizing:border-box}}.ont-guide h2{{margin:2.2em 0 .65em;line-height:1.35}}.ont-guide h3{{margin:1.4em 0 .5em}}
.ont-hero{{background:linear-gradient(135deg,#061426,#07304a);color:#eefcff;border-radius:18px;padding:clamp(20px,5vw,42px);margin-bottom:24px}}
.ont-hero p{{color:#b9dce8}}.ont-hero strong{{color:#54edd3}}.ont-kicker{{font:700 13px/1.4 ui-monospace,monospace;letter-spacing:.12em;color:#54edd3}}
.ont-note{{background:#fff8e8;border-inline-start:4px solid #e7a62b;padding:14px 18px;border-radius:10px;margin:18px 0}}
.ont-card{{background:#fff;border:1px solid var(--line);border-radius:15px;padding:18px;margin:16px 0;box-shadow:0 5px 20px #16374c08}}
.ont-soc{{border-top:4px solid var(--accent,#2fe7cc)}}.ont-soc h2{{color:var(--accent-dark,#087f74)}}
.ont-engine{{font-weight:650;color:var(--accent-dark,#087f74)}}.ont-small{{font-size:.92em;color:var(--muted)}}
.ont-table-wrap{{overflow:auto;max-inline-size:100%;container-type:inline-size;margin:14px 0 22px;border-radius:12px;border:1px solid var(--line);background:#fff}}
.ont-guide table{{border-collapse:separate;border-spacing:0;width:100%;font-size:15px;line-height:1.55}}
.ont-guide caption{{text-align:start;padding:12px 14px;font-weight:700;background:#edf4f7}}
.ont-guide th,.ont-guide td{{padding:11px 13px;border-bottom:1px solid var(--line);text-align:start;vertical-align:top}}
.ont-guide thead{{position:sticky;inset-block-start:0;z-index:1;background:#e6f0f4}}.ont-guide tbody tr:last-child>*{{border-bottom:0}}
.ont-figure{{margin:20px auto;text-align:center}}.ont-figure img{{display:block;width:100%;max-width:960px;height:auto;margin:auto;border-radius:14px;box-shadow:0 10px 30px #0614261f}}
.ont-figure figcaption{{font-size:13px;color:var(--muted);margin-top:8px}}.ont-guide a{{color:#087f9b;text-underline-offset:3px}}
.ont-tags{{display:flex;flex-wrap:wrap;gap:8px}}.ont-tag{{background:#e8f7f4;color:#087f74;border-radius:999px;padding:3px 10px;font-size:13px}}
@container (width < 620px){{.ont-table-wrap table,.ont-table-wrap thead,.ont-table-wrap tbody,.ont-table-wrap tr,.ont-table-wrap th,.ont-table-wrap td{{display:block}}.ont-table-wrap thead{{display:none}}.ont-table-wrap tr{{border-bottom:8px solid var(--paper)}}.ont-table-wrap tbody th{{position:sticky;inset-block-start:0;background:#e6f0f4}}.ont-table-wrap td::before{{content:attr(data-label) ": ";font-weight:700;color:var(--muted)}}}}
</style>
<div class="ont-guide">
<div class="ont-note"><strong>免责声明与风险提示：</strong>这是一份<strong>社区适配资料汇总</strong，不是厂商或 OpenWrt 官方支持承诺。DTS 存在不等于全部功能已验证，更不代表同 SoC 可以通刷。刷机前必须匹配具体机型、硬件版本、固件 profile 和分区布局，并备份 factory、PON/BOSA、Wi-Fi 校准、MAC/SN 等板级数据。</div>
<section class="ont-hero">
<div class="ont-kicker">OPENWRT · PON ONU FIELD GUIDE</div>
<p><strong>运营商光猫不只是桥接设备。</strong>社区已经为多款 PON SoC 做出 OpenWrt、ImmortalWrt、PonWrt 或 ZWRT 适配。本文把目前核对到的 5 个 SoC 家族、27 个去重机型、2.5G/Wi-Fi 硬件和特殊加速能力放在一页里。</p>
</section>
{img('blog-soc-models-1920x1200.png','五个 SoC 与 27 款光猫机型总表')}
<h2>一张表看懂五个 SoC</h2>
{table(['SoC','CPU','加速与卸载','DPI / 安全','CoreMark 参考'],summary_rows,'五个光猫 SoC 的硬件能力与跑分参考')}
<p class="ont-small">跑分按本次资料提供方的最新更正展示：AN7581 约 15000、RTL9617C 约 14000、ZX279133 约 6000；AN7583 与 ZX279132 未测。不同线程数、编译参数和频率的 CoreMark 不应直接横评。</p>
<h2>NSS、NPU、PPE、PE 分别是什么？</h2>
<p><strong>NSS 是 Qualcomm 的加速架构</strong>，本文五款 SoC 都不是高通平台，因此不应标成 NSS。Airoha 使用 NPU/PPE；Realtek 使用 Taroko PE 和 FE/TE；中兴使用 NPU/PPU。这里的 NPU/PPU 是网络数据包加速引擎，不是用于 AI 大模型推理的神经网络算力。</p>
''']

for s in SOCS:
    h=HW[s['slug']]
    accent='#078f80' if s['slug'].startswith('an') else ('#147da8' if s['slug']=='rtl9617c' else '#5a63c8')
    rows=[]
    for m in s['models']:
        tags=h['models'][m['name']]
        note=m.get('note','DTS 机型；以对应项目支持状态为准')
        rows.append([escape(m['vendor']),f'<strong>{escape(m["name"])}</strong>',escape(tags['network']),escape(tags['wifi']),escape(note)])
    parts.append(f'''<section class="ont-card ont-soc" style="--accent-dark:{accent}">
<h2>{s['name']}：{len(s['models'])} 款去重机型</h2>
<p class="ont-engine">{escape(h['engine'])}</p>
<p>{escape(h['offload'])}；{escape(h['dpi'])}。</p>
<p class="ont-small">{escape(h['capability_note'])}。PON 为 {escape(s['pon'].rstrip('*'))}，实际制式仍取决于板载光头和项目适配。</p>
{table(['品牌','型号','有线','无线','版本 / 备注'],rows,s['name']+' 的 DTS 适配机型与硬件标签')}
</section>''')

parts.append('''<section class="ont-card">
<h2>资料来源与持续更新</h2>
<ul>
<li>Airoha 机型与驱动：当前 GWRT 的 AN7581/AN7583 DTS、Linux Airoha NPU/PPE 驱动，以及 <a href="https://github.com/luxinxin0378-create/AN758x-Auto-Flasher">AN758x 多机型刷机工具支持表</a>。</li>
<li>RTL9617C：<a href="https://github.com/crysister/rtl9617c-immortalwrt">主目标与 DTS</a>、<a href="https://github.com/crysister/rtl9617c-packages">PE/DPI/WFO 硬件软件栈</a>。</li>
<li>ZX279132/ZX279133：<a href="https://github.com/fxfall/ZWRT">ZWRT 机型、硬件能力与实测状态表</a>；F7615MV30 另参考 <a href="https://github.com/rodso/f7615mv30-openwrt">独立适配项目</a>。</li>
</ul>
<p>我持有的设备、拆机记录、分区和刷机资料会继续整理到 <a href="https://p.godsun.pro">数码罗记网盘</a>；具体单机文章仍发布在本博客。欢迎补充新 DTS、硬件版本和实测结果，但请同时说明固件分支与验证范围。</p>
</section>
<div class="ont-note"><strong>刷机提醒：</strong>先备份，再操作。不同批次可能更换 PON 光头、2.5G PHY、无线芯片或闪存；不要只凭 SoC 名称互刷。丢失校准数据可能导致 PON 无法注册或无线异常。</div>
</div>''')
# Fix a deliberate tag typo guard before output.
content='\n'.join(parts).replace('</strong，','</strong>，')
(ROOT/'openwrt-ont-soc-guide.html').write_text(content)
payload={'title':TITLE,'slug':SLUG,'status':'draft','content':content,'excerpt':EXCERPT,'categories':[26,13]}
(ROOT/'article-payload.json').write_text(json.dumps(payload,ensure_ascii=False,indent=2))
print(ROOT/'openwrt-ont-soc-guide.html')
print(ROOT/'article-payload.json')
print('HTML bytes:',len(content.encode()))
