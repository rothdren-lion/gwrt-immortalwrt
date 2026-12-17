#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
FF=${FFMPEG:-/tmp/gwrt-publish-tools/node_modules/ffmpeg-static/ffmpeg}
if [[ ! -x "$FF" ]]; then FF=ffmpeg; fi
OUT="$ROOT/2026-12-10-openwrt-ont-soc-guide-1080x1920.mp4"

images=(
  "$ROOT/2026-12-10-ont-soc-poster-1080x1920.png"
  "$ROOT/series/01-soc-model-summary.png"
  "$ROOT/series/02-an7581-models.png"
  "$ROOT/series/03-an7583-models.png"
  "$ROOT/series/04-rtl9617c-models.png"
  "$ROOT/series/05-zx279132-models.png"
  "$ROOT/series/06-zx279133-models.png"
)
for f in "${images[@]}"; do [[ -f "$f" ]] || { echo "Missing $f" >&2; exit 1; }; done

# Transition offsets: 3s,6s,...,18s. Whoosh starts 0.28s earlier.
delays=()
for i in {1..6}; do delays+=( $(( i * 3000 - 280 )) ); done

args=()
for f in "${images[@]}"; do args+=( -loop 1 -t 3.4 -i "$f" ); done
args+=( -i "$ROOT/sfx-whoosh.wav" -i "$ROOT/sfx-bed.wav" )

filter=""
for i in {0..6}; do filter+="[$i:v]fps=30,format=yuv420p,setsar=1[v$i];"; done
prev=v0
for i in {1..6}; do
  filter+="[$prev][v$i]xfade=transition=fade:duration=0.4:offset=$((i*3))[x$i];"
  prev=x$i
done
filter+="[$prev]format=yuv420p[v];"

# Audio: split the whoosh into 6 staggered copies with varied gain, plus a soft bed.
filter+="[7:a]asplit=6[w0][w1][w2][w3][w4][w5];"
gains=(1.00 0.90 0.96 0.84 0.92 1.02)
for i in {0..5}; do
  filter+="[w$i]adelay=${delays[$i]}|${delays[$i]},volume=${gains[$i]}[a$i];"
done
filter+="[a0][a1][a2][a3][a4][a5]amix=inputs=6:normalize=0[mix];"
filter+="[8:a]volume=1.0[bed];"
filter+="[mix][bed]amix=inputs=2:normalize=0,alimiter=limit=0.9,apad,atrim=0:21.4,asetpts=N/SR/TB[a]"

"$FF" -hide_banner -loglevel warning -y "${args[@]}" \
  -filter_complex "$filter" -map '[v]' -map '[a]' \
  -t 21.4 -r 30 -c:v libx264 -preset medium -crf 18 -profile:v high -level 4.2 \
  -pix_fmt yuv420p -c:a aac -b:a 160k -ar 48000 -movflags +faststart \
  -metadata title='光猫也能刷 OpenWrt？27 款机型一次看懂' \
  -metadata comment='数码罗记 godsun.pro｜27 款 DTS 去重机型｜刷机前核对机型并备份校准数据' \
  "$OUT"

echo "$OUT"
