#!/usr/bin/env bash
# ============================================================
# 阶段四：KernelSU Next v3.4.0 (legacy-pixel5) + SUSFS v1.5.5 (NON-GKI, 4.19)
#   完全复刻 7WayneLee/pixel5-kernelsu-next 在 UP1A.231105.001.B2 上验证过的配方：
#     - KSU-Next 锁定提交 8869bd768d6650198810f2395c2762fabefc8557 (UAPI 5, 33306)
#     - 5 个补丁 + SUSFS 4.19 内核补丁 + 3 个源文件拷贝
#     - 版本串钉成官方原值 4.19.278-g7b0944645172-ab10812814 (.scmversion)
#   产物: ~/pixel5/dist_next/Image.lz4
#
# 用法: ./06_add_ksu_next_susfs.sh [工作目录]   （默认 ~/pixel5）
# ⚠️ 刷入后必须用 UAPI 5 的 Manager（官方 release APK 是 UAPI 4，不兼容！）
#    Manager 下载见脚本末尾说明。
# ============================================================
set -euo pipefail

WORKDIR="${1:-$HOME/pixel5}"
KERNEL_DIR="$WORKDIR/private/msm-google"
KERNEL_COMMIT="7b0944645172"
SCMVERSION="-g7b0944645172-ab10812814"
NEXT_REV="8869bd768d6650198810f2395c2762fabefc8557"
NEXT_VERSION=33306
NEXT_TAG="v3.4.0-legacy-pixel5-susfs"
RAW="https://raw.githubusercontent.com/7WayneLee/pixel5-kernelsu-next/main"
CI_DEFCONFIG="arch/arm64/configs/pixel5_ci_defconfig"
OUT_DIR="$WORKDIR/out_next"
DIST_DIR="$WORKDIR/dist_next"
PATCHDIR="$(mktemp -d)"
trap 'rm -rf "$PATCHDIR"' EXIT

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

cd "$KERNEL_DIR"

echo "==== [1/9] 恢复官方基线 $KERNEL_COMMIT ===="
git checkout -f "$KERNEL_COMMIT"
rm -rf KernelSU KernelSU-Next
[ -L drivers/kernelsu ] && rm -f drivers/kernelsu || true
# 清掉 WG 注入残留（05 会重新注入）
sed -i '/CONFIG_WIREGUARD/d; /net\/wireguard/d' net/Makefile net/Kconfig 2>/dev/null || true
rm -f net/wireguard

echo "==== [2/9] 拉取 KernelSU-Next（锁定提交 $NEXT_REV）===="
mkdir -p KernelSU-Next
cd KernelSU-Next
if [ ! -d .git ]; then
    git init -q
    git remote add origin https://github.com/KernelSU-Next/KernelSU-Next.git
    if ! git fetch --depth=1 origin "$NEXT_REV" 2>/dev/null; then
        git remote set-url origin "https://ghproxy.net/https://github.com/KernelSU-Next/KernelSU-Next.git"
        git fetch --depth=1 origin "$NEXT_REV"
    fi
fi
git checkout -q --detach FETCH_HEAD
git rev-parse HEAD | grep -q "^$NEXT_REV" || { echo "! KSU-Next 提交校验失败"; exit 1; }
# 禁用 Kbuild 里联网 fetch --unshallow（版本号由构建参数注入）
sed -i 's|^.*git fetch --unshallow.*$|# History fetch disabled: version is pinned by the build profile.|' kernel/Kbuild
cd "$KERNEL_DIR"

echo "==== [3/9] 下载配方补丁（7WayneLee 验证过的版本）===="
fetch_file "$RAW/patches/0001-redfin-manual-hooks.patch" "$PATCHDIR/0001.patch"
fetch_file "$RAW/patches/0002-next-preserve-stock-seccomp-abi.patch" "$PATCHDIR/0002.patch"
fetch_file "$RAW/patches/0003-next-susfs-4.19.patch" "$PATCHDIR/0003.patch"
fetch_file "$RAW/patches/0004-susfs-prctl.patch" "$PATCHDIR/0004.patch"
fetch_file "$RAW/patches/0005-susfs-next-symbols.patch" "$PATCHDIR/0005.patch"
fetch_file "$RAW/patches/susfs-4.19/kernel_patches/50_add_susfs_in_kernel-4.19.patch" "$PATCHDIR/50_add.patch"
fetch_file "$RAW/patches/susfs-4.19/kernel_patches/fs/susfs.c" "$PATCHDIR/susfs.c"
fetch_file "$RAW/patches/susfs-4.19/kernel_patches/include/linux/susfs.h" "$PATCHDIR/susfs.h"
fetch_file "$RAW/patches/susfs-4.19/kernel_patches/include/linux/susfs_def.h" "$PATCHDIR/susfs_def.h"
fetch_file "$RAW/configs/susfs-4.19.config" "$PATCHDIR/susfs.config"
fetch_file "$RAW/patches/susfs-4.19/ksu_susfs/jni/main.c" "$PATCHDIR/main.c"
# 基础配置必须用验证配方的完整 stock .config 导出：
# 它带 CONFIG_TRIM_UNUSED_KSYMS=y（裁剪时会合并模块 import 符号），
# 用 redbull_defconfig 会导致 KMI 裁剪剥掉 wlan.ko 需要的符号（depmod 报错）。
fetch_file "$RAW/configs/redfin-stock.config" "$PATCHDIR/redfin-stock.config"

echo "==== [4/9] 打补丁: 内核树 ===="
git apply "$PATCHDIR/0001.patch"     # KSU-Next 手动 hooks
git apply "$PATCHDIR/50_add.patch"   # SUSFS 4.19 内核补丁
git apply "$PATCHDIR/0004.patch"     # SUSFS prctl 接口
git apply "$PATCHDIR/0005.patch"     # kallsyms 符号隐藏
cp "$PATCHDIR/susfs.c" fs/susfs.c
cp "$PATCHDIR/susfs.h" include/linux/susfs.h
cp "$PATCHDIR/susfs_def.h" include/linux/susfs_def.h

echo "==== [5/9] 打补丁: KSU-Next 树 ===="
cd KernelSU-Next
git apply "$PATCHDIR/0002.patch"     # 保持官方 seccomp ABI
git apply "$PATCHDIR/0003.patch"     # SUSFS 桥接（susfs_bridge.c 等）
cd "$KERNEL_DIR"

echo "==== [6/9] 接入 drivers/ + 生成配置 ===="
ln -sf "$(realpath --relative-to=drivers KernelSU-Next/kernel)" drivers/kernelsu
grep -q "kernelsu" drivers/Makefile || printf "\nobj-\$(CONFIG_KSU) += kernelsu/\n" >> drivers/Makefile
grep -q 'source "drivers/kernelsu/Kconfig"' drivers/Kconfig || \
    sed -i '/endmenu/i\source "drivers/kernelsu/Kconfig"' drivers/Kconfig

cp "$PATCHDIR/redfin-stock.config" "$CI_DEFCONFIG"
cat >> "$CI_DEFCONFIG" <<'EOF'
CONFIG_KSU=y
CONFIG_KSU_MANUAL_HOOK=y
# CONFIG_KSU_KPROBES_HOOK is not set
# CONFIG_KSU_SYSCALL_TABLE_HOOK is not set
EOF
cat "$PATCHDIR/susfs.config" >> "$CI_DEFCONFIG"

echo "==== [7/9] 钉版本串 + 构建配置 ===="
printf '%s\n' "$SCMVERSION" > .scmversion
cat > "$WORKDIR/pixel5-ci.config" <<'EOF'
KERNEL_DIR=private/msm-google
BUILD_BOOT_IMG=""
. ${ROOT_DIR}/${KERNEL_DIR}/build.config.redbull.common.clang
DEFCONFIG=pixel5_ci_defconfig
POST_DEFCONFIG_CMDS=""
KMI_SYMBOL_LIST=android/abi_gki_aarch64_redbull
TRIM_NONLISTED_KMI=1
BUILD_VENDOR_BOOT_IMG=""
BUILD_INITRAMFS=1
LZ4_RAMDISK=1
COMPRESS_UNSTRIPPED_MODULES=0
UNSTRIPPED_MODULES=""
MAKE_GOALS="Image.lz4 modules"
FILES="arch/arm64/boot/Image.lz4 vmlinux System.map .config Module.symvers"
EOF

echo "==== [8/9] 编译（KSU-Next $NEXT_TAG + SUSFS 1.5.5）===="
cd "$WORKDIR"
BUILD_CONFIG=pixel5-ci.config OUT_DIR="$OUT_DIR" DIST_DIR="$DIST_DIR" SKIP_MRPROPER=1 \
    bash build/build.sh -j"$(nproc)" \
    KSU_VERSION_OVERRIDE=$NEXT_VERSION KSU_VERSION_TAG_OVERRIDE=$NEXT_TAG

echo "==== [9/9] 校验 ===="
strings "$DIST_DIR/vmlinux" | grep -m1 "Linux version" || true
echo "--- KSU/SUSFS 配置:"
grep -E '^CONFIG_KSU' "$DIST_DIR/.config" | head -n 20
echo "--- 产物:"
ls -lh "$DIST_DIR/Image.lz4"
echo
echo "✅ KSU-Next + SUSFS 内核编译完成。uname 应显示 4.19.278-g7b0944645172-ab10812814"
echo
echo "下一步:"
echo "  1) 加入 WireGuard（可选）: ~/scripts/05_add_wireguard.sh $WORKDIR"
echo "  2) 打包: ~/scripts/03_pack_boot.sh <工厂boot.img> $DIST_DIR/Image.lz4 boot_next.img"
echo "  3) 刷入: fastboot flash boot boot_next.img && fastboot reboot"
echo
echo "⚠️ Manager 必须用 UAPI 5 构建（官方 release APK 是 UAPI 4，不兼容！）:"
echo "   登录 GitHub 后打开 https://github.com/KernelSU-Next/KernelSU-Next/actions/runs/37513294225"
echo "   下载名为 manager 的 artifact，解压得到 KernelSU_Next_v3.4.0-29-g3daa5787_33323-release.apk"
echo "   装之前先卸载旧的 KSU Manager（me.weishu.kernelsu）。"
echo "   若该 artifact 已过期: 用官方 release 页上 versionCode >= 33323 (UAPI 5) 的较新 APK。"
echo "   SUSFS 挂载模块: ~/scripts/07_build_susfs_module.sh $WORKDIR"
echo "   回退: fastboot flash boot boot_ksu_wg.img（0.9.5 + WireGuard 那版）"
