#!/usr/bin/env python3
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/gwrt-select-models.py"
cases = (
    (
        "multi-profile",
        "CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_cudy_tr3000-256mb-v1=y\n"
        "CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_qihoo_360t7-ubi=y\n",
        "cudy_tr3000-256mb-v1",
    ),
    (
        "single-profile",
        "CONFIG_TARGET_qualcommbe_ipq53xx_DEVICE_jdcloud_re-cs-06=y\n",
        "jdcloud_re-cs-06",
    ),
    (
        # Per-device rootfs is a global target option, not a device profile.
        # 261214-06 lost it (and therefore every DEVICE_PACKAGES entry) because
        # the device regex matched TARGET_PER_DEVICE_ROOTFS as device "ROOTFS".
        "per-device-rootfs",
        "CONFIG_TARGET_DEVICE_airoha_an7581_DEVICE_h3c_hm2004-du=y\n"
        "CONFIG_TARGET_DEVICE_airoha_an7581_DEVICE_nokia_valyrian=y\n"
        "CONFIG_TARGET_DEVICE_PACKAGES_airoha_an7581_DEVICE_h3c_hm2004-du=\"\"\n"
        "CONFIG_TARGET_PER_DEVICE_ROOTFS=y\n"
        "CONFIG_TARGET_MULTI_PROFILE=y\n",
        "h3c_hm2004-du",
        ("CONFIG_TARGET_PER_DEVICE_ROOTFS=y", "CONFIG_TARGET_MULTI_PROFILE=y",
         "CONFIG_TARGET_DEVICE_PACKAGES_airoha_an7581_DEVICE_h3c_hm2004-du=\"\""),
    ),
)

for case in cases:
    label, source, selected = case[:3]
    preserved = case[3] if len(case) > 3 else ()
    with TemporaryDirectory(prefix="gwrt-model-select-") as directory:
        config = Path(directory) / ".config"
        config.write_text(source)
        result = subprocess.run(
            [sys.executable, str(SCRIPT), str(config), selected],
            cwd=ROOT,
            text=True,
            capture_output=True,
        )
        if result.returncode:
            raise SystemExit(f"{label} selection failed: {result.stderr}{result.stdout}")
        resolved = config.read_text()
        if f"DEVICE_{selected}=y" not in resolved:
            raise SystemExit(f"{label} did not retain {selected}")
        if "qihoo_360t7-ubi=y" in resolved:
            raise SystemExit("360T7 UBI profile was not removed")
        for line in preserved:
            if line not in resolved:
                raise SystemExit(f"{label} dropped global option: {line}")
        if label == "per-device-rootfs" and "nokia_valyrian=y" in resolved:
            raise SystemExit("unselected profile was not removed")

print("PASS: multi-profile, single-profile and per-device rootfs model selection")
