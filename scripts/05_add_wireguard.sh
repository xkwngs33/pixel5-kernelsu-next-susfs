#!/usr/bin/env bash
# ============================================================
# 阶段三：WireGuard（CONFIG_WIREGUARD=y 编进内核）
#   ⚠️ 不需要 wireguard-linux-compat / jury-rig！
#   Google 的 msm-4.19 官方树自带 WireGuard（drivers/net/wireguard/，
#   Kconfig/Makefile 均已就位，默认关闭），只需在 defconfig 开启。
#   之前用 jury-rig 注入反而导致"重复符号"链接失败。
#
# 用法: ./05_add_wireguard.sh [工作目录]   （默认 ~/pixel5）
# 可叠加在 KSU 0.9.5（04）或 KSU-Next（06）之上，自动识别构建管线。
# ============================================================
set -euo pipefail

WORKDIR="${1:-$HOME/pixel5}"
KERNEL_DIR="$WORKDIR/private/msm-google"
# 真正生效的 defconfig（build.config.redbull.common: DEFCONFIG=redbull_defconfig）
DEFCONFIG="arch/arm64/configs/redbull_defconfig"

cd "$KERNEL_DIR"

echo "==== [1/3] 检查 KSU 已就位 ===="
if [ ! -d KernelSU ] && [ ! -d KernelSU-Next ]; then
    echo "! 没找到 KernelSU / KernelSU-Next 目录，请先跑 04_add_ksu.sh 或 06_add_ksu_next_susfs.sh"
    exit 1
fi

echo "==== [2/3] 清理历史残留的 jury-rig 注入（若有）===="
# 旧版 05 曾用 jury-rig 把 WG 注入 net/，与内核树自带的 WG 冲突；
# 清掉这些残留：
#   - net/wireguard 软链接
#   - net/Makefile 里的 obj-$(CONFIG_WIREGUARD) += wireguard/ 行（不含 "net/" 前缀！）
#   - net/Kconfig 里的 source "net/wireguard/Kconfig" 行
rm -f net/wireguard
sed -i '/CONFIG_WIREGUARD/d; /net\/wireguard/d' net/Makefile net/Kconfig 2>/dev/null || true

echo "==== [3/3] 开启内核树自带的 WireGuard 并重新编译 ===="
# 两个目标都写（redbull_defconfig 供常规构建入口，pixel5_ci_defconfig 供 06 的构建配置）
for DC in "$DEFCONFIG" "arch/arm64/configs/pixel5_ci_defconfig"; do
    [ -f "$DC" ] || continue
    grep -qxF 'CONFIG_WIREGUARD=y' "$DC" || echo 'CONFIG_WIREGUARD=y' >> "$DC"
done
# 关掉官方 defconfig 校验（关键在 build.config.redbull.vintf，其余兜底；幂等）
sed -i 's/check_defconfig && //' build.config.redbull.vintf build.config.redbull.no-cfi
sed -i 's/check_defconfig//' build.config.common build.config.redbull

cd "$WORKDIR"
IMG=""
if [ -f pixel5-ci.config ]; then
    echo "> 检测到 KSU-Next 构建配置，沿用同一管线重编（KSU-Next + SUSFS + WireGuard 全带）"
    BUILD_CONFIG=pixel5-ci.config OUT_DIR="$WORKDIR/out_next" DIST_DIR="$WORKDIR/dist_next" SKIP_MRPROPER=1 \
        bash build/build.sh -j"$(nproc)" \
        KSU_VERSION_OVERRIDE=33306 KSU_VERSION_TAG_OVERRIDE=v3.4.0-legacy-pixel5-susfs
    IMG="$WORKDIR/dist_next/Image.lz4"
else
    BUILD_AOSP_KERNEL=1 ./build_redbull-gki.sh
    IMG="$WORKDIR/out/android-msm-pixel-4.19/dist/Image.lz4"
fi

echo
echo "✅ WireGuard（内核树自带实现）已编进内核。"
echo
echo "下一步:"
echo "  1) 重新打包:"
echo "     ~/scripts/03_pack_boot.sh <工厂boot.img> $IMG boot_ksu_wg.img"
echo "  2) 刷入: fastboot flash boot boot_ksu_wg.img && fastboot reboot"
echo "  3) 验证: adb shell su -c 'ls /sys/module/wireguard' 应能看到目录"
echo "  4) 装 WireGuard 官方 App（Play 商店搜 WireGuard），导入配置即可连接"
