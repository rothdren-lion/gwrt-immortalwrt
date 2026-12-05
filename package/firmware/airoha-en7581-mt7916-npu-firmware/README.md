# airoha-en7581-mt7916-npu-firmware

Vendor 98K NPU firmware for MT7916 RX offload on EN7581, shipped with three
TDMA stability guards from Enceka/ponwrt `wifi/offload-fixes` (commit
`17b013f5`, 2026-12-05) pre-applied:

1. `tdma_length_guard.py` — reject RX lengths <= header+2
2. `pipeline_order.py` — protocol-order dual-core RX handoff + fences
3. `tdma_enqueue_lock.py` — serialize TDMA enqueue via hardware lock 10,
   trampoline at 0x3F000

Regenerate from the unmodified vendor image:

    python3 tools/tdma_length_guard.py files/en7581_MT7916_npu_rv32.bin.orig /tmp/a.bin
    python3 tools/pipeline_order.py  /tmp/a.bin /tmp/b.bin
    python3 tools/tdma_enqueue_lock.py /tmp/b.bin files/en7581_MT7916_npu_rv32.bin

Hashes:
- vendor rv32: d74aa2f81214fda24725529a6000bb05c22c2da6f40dfd63f0c20ef067db08af
- guarded rv32: c2ac0920cf8ba5cf9a3168335ab0557d04cf83afc5090b40afaff207c3140339
- data:        11013d492120f406586413bad2689305f2713da2f0ebdde21feaf03fc93b0e3a

Rollback: point `install` at `files/en7581_MT7916_npu_rv32.bin.orig`.
