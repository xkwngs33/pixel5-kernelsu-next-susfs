#!/usr/bin/env bash
# ============================================================
# 构建 SUSFS mountless 挂载模块 zip（配合 06 的 KSU-Next+SUSFS 内核）
#   完全按 7WayneLee 的 package_susfs.py 结构打包。
#   产物: ~/pixel5/pixel5-susfs-module-v1.5.5.zip
#   用法: 刷入 06 的内核并确认 Manager 工作后，在 Manager 里安装此 zip。
# ============================================================
set -euo pipefail

WORKDIR="${1:-$HOME/pixel5}"
RAW="https://raw.githubusercontent.com/7WayneLee/pixel5-kernelsu-next/main"
KREL="4.19.278-g7b0944645172-ab10812814"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT

command -v aarch64-linux-gnu-gcc >/dev/null || {
    echo "! 需要 aarch64-linux-gnu-gcc: sudo apt install -y gcc-aarch64-linux-gnu"
    exit 1
}
command -v zip >/dev/null || { echo "! 需要 zip: sudo apt install -y zip"; exit 1; }

fetch_file() {
    local url="$1" out="$2"
    local mirrors=(
        "$url"
        "https://cdn.jsdelivr.net/gh/7WayneLee/pixel5-kernelsu-next@main/${url#*/main/}"
        "https://ghproxy.net/$url"
    )
    for m in "${mirrors[@]}"; do
        if curl -fLsS "$m" -o "$out"; then return 0; fi
    done
    return 1
}

echo "==== [1/3] 下载并适配 main.c ===="
fetch_file "$RAW/patches/susfs-4.19/ksu_susfs/jni/main.c" "$BUILD/main.c"
fetch_file "$RAW/patches/susfs-4.19/LICENSE" "$BUILD/LICENSE"
sed -i 's|#include <android/log.h>|#include <limits.h> /* Static Linux build; Android logging is unused. */|' "$BUILD/main.c"
grep -q 'is_statically;' "$BUILD/main.c" || { echo "! main.c 结构变化，需人工检查"; exit 1; }
sed -i -E 's|bool([[:space:]]*)is_statically;|int\1is_statically;|' "$BUILD/main.c"

echo "==== [2/3] 静态编译 ksu_susfs ===="
aarch64-linux-gnu-gcc -static -O2 -Wall -Wextra -Wno-unused-parameter \
    -Dst_atime_nsec=st_atim.tv_nsec -Dst_mtime_nsec=st_mtim.tv_nsec \
    -Dst_ctime_nsec=st_ctim.tv_nsec -Dst_atimensec=st_atim.tv_nsec \
    -Dst_mtimensec=st_mtim.tv_nsec -Dst_ctimensec=st_ctim.tv_nsec \
    "$BUILD/main.c" -o "$BUILD/ksu_susfs"
aarch64-linux-gnu-strip "$BUILD/ksu_susfs"

echo "==== [3/3] 打包模块 zip ===="
cd "$BUILD"
cat > module.prop <<'EOF'
id=pixel5_susfs
name=Pixel 5 SUSFS (KernelSU Next)
version=v1.5.5-pixel5
versionCode=15501
author=Pixel 5 KernelSU Next Builder
description=Stock Android 14 B2; SUSFS 1.5.5 NON-GKI. No mounts, SUS_SU or attestation credentials.
EOF
cat > customize.sh <<'EOF'
#!/system/bin/sh
[ "$KSU" = true ] || abort "KernelSU Next is required"
[ "$(getprop ro.product.device)" = redfin ] || abort "Pixel 5 / redfin only"
chmod 755 "$MODPATH/ksu_susfs"
[ "$("$MODPATH/ksu_susfs" show version)" = v1.5.5 ] || abort "Boot the matching SUSFS 1.5.5 kernel first"
ui_print "SUSFS 1.5.5 NON-GKI verified"
ui_print "Reboot to apply path hiding and stock uname"
touch "$MODPATH/skip_mount"
EOF
cat > post-fs-data.sh <<EOF
#!/system/bin/sh
MODDIR=\${0%/*}
BIN="\$MODDIR/ksu_susfs"
STATUS="\$MODDIR/status.txt"
if [ "\$("\$BIN" show version)" != v1.5.5 ]; then
  echo "Matching SUSFS kernel is not running; configuration skipped" > "\$STATUS"
  exit 0
fi
"\$BIN" enable_log 0
"\$BIN" set_uname '$KREL' '#1 SMP PREEMPT Thu Sep 7 05:43:03 UTC 2023' || {
  echo "SUSFS uname configuration failed" > "\$STATUS"
  exit 0
}
if [ -d /data/adb ]; then
  "\$BIN" add_sus_path /data/adb || {
    echo "SUSFS path configuration failed" > "\$STATUS"
    exit 0
  }
fi
echo "SUSFS v1.5.5: stock uname and /data/adb path hiding applied" > "\$STATUS"
EOF
touch skip_mount
chmod 755 customize.sh post-fs-data.sh ksu_susfs
zip -q -r "$WORKDIR/pixel5-susfs-module-v1.5.5.zip" \
    module.prop customize.sh post-fs-data.sh skip_mount ksu_susfs LICENSE
echo "✅ $WORKDIR/pixel5-susfs-module-v1.5.5.zip"
echo "   在 KSU-Next Manager 里安装它，重启后生效（uname 伪装 + /data/adb 路径隐藏）。"
