#!/usr/bin/env bash
# ============================================================
# Pixel 5 (redfin) 官方原版 Android 14 内核编译
#   固件:   UP1A.231105.001.B2
#   内核:   4.19.278-g7b0944645172-ab10812814
#   分支:   android-msm-redbull-4.19-android14-qpr3
#   提交:   7b0944645172（与你设备内核完全同源）
#
# 用法: ./02_build_stock.sh [工作目录]   （默认 ~/pixel5）
# 可断点续传：sync 中断后重跑即可。
# ============================================================
set -euo pipefail

WORKDIR="${1:-$HOME/pixel5}"
KERNEL_COMMIT="7b0944645172"
MANIFEST_BRANCH="android-msm-redbull-4.19-android14-qpr3"
DIST="$WORKDIR/out/android-msm-pixel-4.19/dist"

export PATH="$HOME/bin:$PATH"

echo "==== 预检 ===="
df -h "$HOME" | tail -n 1
free -h | sed -n 2p

if ! command -v repo >/dev/null 2>&1; then
    echo "! 找不到 repo 工具，请先运行 01_setup_env.sh"
    exit 1
fi

echo "==== [1/3] 同步官方源码（分支 $MANIFEST_BRANCH）===="
mkdir -p "$WORKDIR"
cd "$WORKDIR"
if [ ! -d .repo ]; then
    repo init -u https://android.googlesource.com/kernel/manifest \
        -b "$MANIFEST_BRANCH" --repo-rev=v2.54
fi
repo sync -c --no-tags -j"$(nproc)" --fail-fast

echo "==== [2/3] 内核源码切到官方提交 $KERNEL_COMMIT ===="
cd "$WORKDIR/private/msm-google"
git checkout "$KERNEL_COMMIT"
git log -1 --oneline
cd "$WORKDIR"

echo "==== [3/3] 编译（BUILD_AOSP_KERNEL=1 从源码构建）===="
BUILD_AOSP_KERNEL=1 ./build_redbull-gki.sh

echo
echo "============================================"
echo "编译完成。产物:"
ls -lh "$DIST/"
echo "============================================"
echo "版本串校验（应包含 4.19.278 与 g7b0944645172）:"
strings "$DIST/Image" | grep -m1 "Linux version" || \
    echo "! 未在 Image 中找到版本串，请检查编译日志"
echo
echo "下一步: 用 03_pack_boot.sh 把 $DIST/Image.lz4 换进官方 boot.img。"
