#!/usr/bin/env bash
# ============================================================
# 阶段二：给官方内核加 KernelSU v0.9.5（非 GKI / 手动 hook 模式）
#   基线: 提交 7b0944645172 + redbull_defconfig
#   方案与社区在 UP1A.231105.001.B2 上验证过的完全一致:
#     - KSU 官方 v0.9.5（此内核上验证过的版本）
#     - 4.19 手动 hook patch (ksu_hooks_4.19.patch)
#     - CONFIG_KSU=y + CONFIG_TMPFS_XATTR=y（+ 缺失时补 KPROBES/KALLSYMS_ALL）
#     - 保留官方 CFI/LTO/MODVERSIONS
#
# 用法: ./04_add_ksu.sh [工作目录]   （默认 ~/pixel5）
# 完成后用 03_pack_boot.sh 重新打包刷入，再装 KernelSU Manager。
# ============================================================
set -euo pipefail

WORKDIR="${1:-$HOME/pixel5}"
KERNEL_COMMIT="7b0944645172"
KSU_TAG="v0.9.5"
KERNEL_DIR="$WORKDIR/private/msm-google"
# 真正生效的 defconfig（build.config.redbull.common: DEFCONFIG=redbull_defconfig）
DEFCONFIG="arch/arm64/configs/redbull_defconfig"

cd "$KERNEL_DIR"

echo "==== [1/6] 恢复官方基线 $KERNEL_COMMIT ===="
git checkout -f "$KERNEL_COMMIT"
rm -rf KernelSU
[ -L drivers/kernelsu ] && rm -f drivers/kernelsu || true

echo "==== [2/6] 拉取 KernelSU $KSU_TAG（失败自动换 ghproxy 镜像）===="
if ! git clone --depth 1 -b "$KSU_TAG" https://github.com/tiann/KernelSU KernelSU 2>/dev/null; then
    git clone --depth 1 -b "$KSU_TAG" https://ghproxy.net/https://github.com/tiann/KernelSU KernelSU
fi

echo "==== [3/6] 接入 drivers/ ===="
ln -sf "$(realpath --relative-to=drivers KernelSU/kernel)" drivers/kernelsu
grep -q "kernelsu" drivers/Makefile || printf "\nobj-\$(CONFIG_KSU) += kernelsu/\n" >> drivers/Makefile
grep -q 'source "drivers/kernelsu/Kconfig"' drivers/Kconfig || \
    sed -i '/endmenu/i\source "drivers/kernelsu/Kconfig"' drivers/Kconfig

echo "==== [4/6] 下载并应用 4.19 手动 hook 补丁 ===="
PATCH_URLS=(
  "https://raw.githubusercontent.com/DNNDHH/kernel_patches/main/ksu_hooks_4.19.patch"
  "https://cdn.jsdelivr.net/gh/DNNDHH/kernel_patches@main/ksu_hooks_4.19.patch"
  "https://ghproxy.net/https://raw.githubusercontent.com/DNNDHH/kernel_patches/main/ksu_hooks_4.19.patch"
)
PATCH_DONE=0
for u in "${PATCH_URLS[@]}"; do
    if curl -fLsS "$u" -o ksu_hooks_4.19.patch; then PATCH_DONE=1; break; fi
done
[ "$PATCH_DONE" -eq 1 ] || { echo "! 补丁下载失败，请检查网络"; exit 1; }

# 修复上游补丁的一处笔误: "--- ./fs/openc" -> "--- ./fs/open.c"（否则该 hunk 无法定位文件）
if grep -q '^--- ./fs/openc' ksu_hooks_4.19.patch; then
    sed -i 's|^--- ./fs/openc\t|--- ./fs/open.c\t|' ksu_hooks_4.19.patch
    echo "> 已修正上游补丁的 fs/open.c 头部笔误"
fi

patch -p1 --fuzz=3 < ksu_hooks_4.19.patch
echo "> 补丁应用成功"

echo "==== [5/6] 修改 defconfig ===="
# 注意：真正生效的 defconfig 是 redbull_defconfig
# （build.config.redbull.common 里 DEFCONFIG=redbull_defconfig），
# 不是 redbull-gki_defconfig！
# KSU 的 Kconfig 是 default y（所以之前加错文件也碰巧编进去了），
# 但 CONFIG_TMPFS_XATTR（KSU 模块挂载需要）必须显式加上。
grep -qxF 'CONFIG_KSU=y' "$DEFCONFIG" || echo 'CONFIG_KSU=y' >> "$DEFCONFIG"
grep -qxF 'CONFIG_TMPFS_XATTR=y' "$DEFCONFIG" || echo 'CONFIG_TMPFS_XATTR=y' >> "$DEFCONFIG"

# 关掉官方 defconfig 校验。
# 关键: build_redbull-gki.sh 实际用的是 build.config.redbull.vintf，
# 它在文件末尾自己定义了 POST_DEFCONFIG_CMDS="check_defconfig && update_config"
# （覆盖其他文件的设置），必须 sed 它；其余文件为其他构建入口兜底（幂等）。
sed -i 's/check_defconfig && //' build.config.redbull.vintf build.config.redbull.no-cfi
sed -i 's/check_defconfig//' build.config.common build.config.redbull
cd "$WORKDIR"

echo "==== [6/6] 重新编译 ===="
BUILD_AOSP_KERNEL=1 ./build_redbull-gki.sh

echo
echo "✅ KSU 内核编译完成。"
echo "   uname 会出现 -dirty 后缀（源码被打了补丁），正常现象。"
echo
echo "下一步:"
echo "  1) 重新打包:"
echo "     ~/scripts/03_pack_boot.sh <工厂boot.img> $WORKDIR/out/android-msm-pixel-4.19/dist/Image.lz4 boot_ksu.img"
echo "  2) 刷入: fastboot flash boot boot_ksu.img && fastboot reboot"
echo "  3) 安装 KernelSU Manager:"
echo "     https://github.com/tiann/KernelSU/releases/tag/v0.9.5  (v0.9.5 的 APK)"
echo "     国内加速: https://ghproxy.net/https://github.com/tiann/KernelSU/releases/download/v0.9.5/<apk文件名>"
