#!/usr/bin/env bash
# ============================================================
# 打包 boot.img（复刻 7WayneLee 验证过的 Pixel 5 打包法）
#
# 用法: ./03_pack_boot.sh <官方boot.img> <Image.lz4> <输出boot.img> [模式] [分区大小]
#
#   模式 full（默认，推荐）: 字节级替换内核（官方 header 原封不动）+
#                           用 testkey 按官方原 footer 的 salt/rollback/properties
#                           重新生成 AVB footer，输出完整分区大小镜像。
#                           这是 7WayneLee 在 UP1A.231105.001.B2 上真机验证过的路径。
#   模式 vbmeta: 旧的解包重建 + 擦除 footer（0.9.5 时代用过，兼容保留）
#   模式 footer: 旧的解包重建 + 自签 footer（flags=2）
#
#   分区大小默认 100663296 (0x6000000)，以 fastboot getvar partition-size:boot_a 为准。
# ============================================================
set -euo pipefail

STOCK_BOOT="$(readlink -f "${1:?缺少参数: 官方 boot.img 路径}")"
KERNEL_LZ4="$(readlink -f "${2:?缺少参数: Image.lz4 路径}")"
OUT_BOOT="$(readlink -f "${3:?缺少参数: 输出 boot.img 路径}")"
MODE="${4:-full}"
PART_SIZE="${5:-100663296}"

TREE="${TREE:-$HOME/pixel5}"
MKBOOTIMG="$TREE/tools/mkbootimg/mkbootimg.py"
UNPACK="$TREE/tools/mkbootimg/unpack_bootimg.py"
PACKTOOLS="$HOME/.pixel5_pack"
RAW="https://raw.githubusercontent.com/7WayneLee/pixel5-kernelsu-next/main"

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

[ -e "$STOCK_BOOT" ] || { echo "! 找不到 $STOCK_BOOT"; exit 1; }
[ -e "$KERNEL_LZ4" ] || { echo "! 找不到 $KERNEL_LZ4"; exit 1; }
[ -d "${OUT_BOOT%/*}" ] || { echo "! 输出目录不存在: ${OUT_BOOT%/*}"; exit 1; }

if [ "$MODE" = "full" ]; then
    echo "==== full 模式：字节级替换内核 + 重新生成 AVB footer（验证配方打包法）===="

    if ! python3 -c "import cryptography" 2>/dev/null; then
        echo "! 需要 python3-cryptography: sudo apt install -y python3-cryptography"
        exit 1
    fi
    mkdir -p "$PACKTOOLS/vendor"
    # 使用 7WayneLee 仓库缓存的纯 Python 版 avbtool：
    # 树内 prebuilts/build-tools 的 avbtool 是 zipapp 自解压二进制，
    # 只能当命令行用，无法作为模块导入。
    fetch_file "$RAW/tools/vendor/avbtool.py" "$PACKTOOLS/vendor/avbtool.py"
    [ -f "$PACKTOOLS/vendor/testkey_rsa2048.pem" ] || \
        fetch_file "$RAW/tools/vendor/testkey_rsa2048.pem" "$PACKTOOLS/vendor/testkey_rsa2048.pem"

    # 自包含打包脚本（字节级替换与 AVB footer 再生成逻辑
    # 改编自 7WayneLee/pixel5-kernelsu-next (MIT License) 的
    # tools/avb_boot.py 与 tools/common.py，版权归原作者所有。）
    cat > "$PACKTOOLS/pack_full.py" <<'PYEOF'
# SPDX-License-Identifier: MIT
# 部分代码改编自 7WayneLee/pixel5-kernelsu-next (MIT License):
#   tools/avb_boot.py, tools/common.py
# 完整声明见仓库 NOTICE.md。
import hashlib
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from vendor import avbtool

TEST_KEY = Path(__file__).resolve().parent / "vendor" / "testkey_rsa2048.pem"


def run_avb(*args):
    avbtool_py = Path(__file__).resolve().parent / "vendor" / "avbtool.py"
    r = subprocess.run([sys.executable, str(avbtool_py), *args],
                       text=True, capture_output=True)
    if r.returncode:
        raise RuntimeError(f"AVB {args[0]} failed: {r.stderr.strip()}")
    return r.stdout


def read_metadata(path):
    image = avbtool.ImageHandler(str(path), read_only=True)
    try:
        footer, header, descriptors, size = avbtool.Avb()._parse_image(image)
        if footer is None or image.is_sparse or header.flags or header.rollback_index_location:
            raise RuntimeError("Unsupported stock boot AVB layout")
        hashes = [d for d in descriptors if isinstance(d, avbtool.AvbHashDescriptor)]
        props = [d for d in descriptors if isinstance(d, avbtool.AvbPropertyDescriptor)]
        if len(hashes) != 1 or len(hashes) + len(props) != len(descriptors):
            raise RuntimeError("Unexpected stock boot AVB descriptors")
        descriptor = hashes[0]
        if (descriptor.partition_name != "boot" or descriptor.hash_algorithm != "sha256"
                or descriptor.flags or descriptor.image_size != footer.original_image_size
                or not 0 < descriptor.image_size <= footer.vbmeta_offset < size - 64):
            raise RuntimeError("Unsupported stock boot hash descriptor")
        image.seek(0)
        hashed = hashlib.sha256(descriptor.salt + image.read(descriptor.image_size)).digest()
        if hashed != descriptor.digest:
            raise RuntimeError("Stock boot AVB payload hash mismatch（输入必须是纯净的官方 boot 镜像）")
        properties = [(d.key, d.value.decode("utf-8")) for d in props]
        return {"rollback_index": header.rollback_index,
                "salt": descriptor.salt.hex(), "properties": properties}
    except avbtool.AvbError as error:
        raise RuntimeError(f"Invalid stock boot AVB metadata: {error}") from error
    finally:
        image._image.close()


def boot_parts(data):
    if len(data) < 4096 or data[:8] != b"ANDROID!":
        raise RuntimeError("Not an Android boot image")
    if struct.unpack_from("<I", data, 40)[0] != 3:
        raise RuntimeError("Only Pixel 5 boot header v3 is supported")
    kernel_size, ramdisk_size, _, header_size = struct.unpack_from("<4I", data, 8)
    ramdisk_offset = 4096 + ((kernel_size + 4095) & ~4095)
    if not kernel_size or header_size != 1580 or ramdisk_offset + ramdisk_size > len(data):
        raise RuntimeError("Invalid boot image sizes")
    return data[4096:4096 + kernel_size], data[ramdisk_offset:ramdisk_offset + ramdisk_size]


def replace_kernel(stock, kernel):
    _, ramdisk = boot_parts(stock)
    if not kernel or kernel[:4] not in (b"\x04\x22\x4d\x18", b"\x02\x21\x4c\x18"):
        raise RuntimeError("Expected Image.lz4; do not use Image.lz4-dtb")
    header = bytearray(stock[:4096])
    struct.pack_into("<I", header, 8, len(kernel))
    payload = bytes(header) + kernel
    payload += bytes((-len(payload)) % 4096)
    payload += ramdisk
    payload += bytes((-len(payload)) % 4096)
    return payload


def main():
    stock_path = Path(sys.argv[1])
    kernel_path = Path(sys.argv[2])
    out_path = Path(sys.argv[3])
    partition_size = int(sys.argv[4])

    metadata = read_metadata(stock_path)
    stock = stock_path.read_bytes()
    patched = replace_kernel(stock, kernel_path.read_bytes())
    if len(patched) > partition_size - 4096:
        raise RuntimeError("Patched image exceeds the partition capacity")

    with tempfile.TemporaryDirectory(prefix="pixel5-avb-") as td:
        image = Path(td) / "boot.img"
        image.write_bytes(patched)
        args = ["add_hash_footer", "--image", str(image), "--partition_name", "boot",
                "--partition_size", str(partition_size), "--algorithm", "SHA256_RSA2048",
                "--key", str(TEST_KEY), "--rollback_index", str(metadata["rollback_index"]),
                "--salt", metadata["salt"]]
        for key, value in metadata["properties"]:
            args.extend(["--prop", f"{key}:{value}"])
        run_avb(*args)
        run_avb("verify_image", "--image", str(image), "--key", str(TEST_KEY))
        result = image.read_bytes()
        if len(result) != partition_size or result[:len(patched)] != patched:
            raise RuntimeError("AVB round-trip changed boot payload")
        out_path.write_bytes(result)
    print(f"OK {out_path} ({partition_size} bytes, AVB footer regenerated)")


main()
PYEOF

    echo "> 输入 boot 镜像: $STOCK_BOOT ($(stat -c%s "$STOCK_BOOT") 字节)"
    echo "> 分区大小: $PART_SIZE"
    python3 "$PACKTOOLS/pack_full.py" "$STOCK_BOOT" "$KERNEL_LZ4" "$OUT_BOOT" "$PART_SIZE"

    echo
    echo "✅ 生成完毕: $OUT_BOOT"
    echo
    echo "刷机 (Windows PowerShell, 手机进 fastboot):"
    echo "  先无损试启: fastboot boot $OUT_BOOT"
    echo "  能进系统后再: fastboot flash boot $OUT_BOOT"
    echo "  fastboot reboot"
    echo "救砖: 刷回之前能用的 boot.img（如 boot_ksu_wg.img）即可，数据无损。"
    exit 0
fi

# ===== 旧模式（vbmeta / footer）：解包重建 =====
for f in "$STOCK_BOOT" "$KERNEL_LZ4" "$MKBOOTIMG" "$UNPACK"; do
    [ -e "$f" ] || { echo "! 找不到 $f"; exit 1; }
done
AVBTOOL=""
for cand in "$TREE/prebuilts/build-tools/linux-x86/bin/avbtool" \
            "$TREE/prebuilts/kernel-build-tools/linux-x86/bin/avbtool" \
            "$TREE/external/avb/avbtool"; do
    [ -e "$cand" ] && AVBTOOL="$cand" && break
done
[ -n "$AVBTOOL" ] || { echo "! 找不到 avbtool"; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==== 解包官方 boot.img ===="
python3 "$UNPACK" --boot_img "$STOCK_BOOT" --out "$WORK/unpack" | tee "$WORK/info.txt"

echo "==== 提取重建参数 ===="
declare -a ARGS=()
if python3 "$UNPACK" --boot_img "$STOCK_BOOT" --out "$WORK/unpack" \
        --format=mkbootimg -0 > "$WORK/args_null" 2> /dev/null; then
    while IFS= read -r -d '' arg; do
        ARGS+=("$arg")
    done < "$WORK/args_null"
else
    HV=$(grep 'boot image header version:' "$WORK/info.txt" | awk '{print $NF}')
    OSV=$(grep '^os version:' "$WORK/info.txt" | awk '{print $NF}')
    OSPL=$(grep '^os patch level:' "$WORK/info.txt" | awk '{print $NF}')
    CMDLINE=$(sed -n 's/^command line args: //p' "$WORK/info.txt")
    [ "${HV:-0}" -ge 3 ] || { echo "! 旧工具路径只支持 v3+，请提交 info.txt 内容以便排查"; exit 1; }
    ARGS+=(--header_version "$HV" --os_version "$OSV" --os_patch_level "$OSPL")
    ARGS+=(--ramdisk "$WORK/unpack/ramdisk" --cmdline "$CMDLINE")
fi
KERNEL_SET=0
for ((i=0; i<${#ARGS[@]}; i++)); do
    if [ "${ARGS[i]}" == "--kernel" ]; then
        ARGS[i+1]="$KERNEL_LZ4"; KERNEL_SET=1; break
    fi
done
[ "$KERNEL_SET" -eq 1 ] || ARGS+=(--kernel "$KERNEL_LZ4")

echo "==== 生成新 boot.img ===="
python3 "$MKBOOTIMG" "${ARGS[@]}" --output "$OUT_BOOT"

echo "==== AVB 处理: 模式=$MODE ===="
case "$MODE" in
vbmeta)
    python3 "$AVBTOOL" erase_footer --image "$OUT_BOOT"
    ;;
footer)
    if ! python3 -c "import cryptography" 2>/dev/null; then
        echo "! 需要 python3-cryptography: sudo apt install -y python3-cryptography"
        exit 1
    fi
    KEY="$HOME/.pixel5_avb_key.pem"
    [ -f "$KEY" ] || openssl genrsa -out "$KEY" 4096
    python3 "$AVBTOOL" erase_footer --image "$OUT_BOOT"
    python3 "$AVBTOOL" add_hash_footer --image "$OUT_BOOT" --partition_name boot \
        --partition_size "$PART_SIZE" --key "$KEY" --algorithm SHA256_RSA4096 --flags 2
    ;;
*)
    echo "! 未知模式: $MODE (可选 full|vbmeta|footer)"
    exit 1
    ;;
esac

echo
echo "✅ 生成完毕: $OUT_BOOT"
echo "刷机: fastboot flash boot $OUT_BOOT && fastboot reboot"
