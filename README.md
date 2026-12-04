# Pixel 5 Kernel Builder

以 Google 官方源码为基准，编译 Pixel 5 (`redfin`) Android 14 内核，并移植
KernelSU Next、SUSFS 与 WireGuard 的脚本集合。

所有脚本均在以下环境中真机验证：

| 项 | 值 |
| --- | --- |
| 设备 | Google Pixel 5 (`redfin`) |
| 固件 | `UP1A.231105.001.B2`（Android 14.0.0_r13） |
| 官方内核 | `4.19.278-g7b0944645172-ab10812814` |
| 内核源码分支 | `android-msm-redbull-4.19-android14-qpr3` |
| 锁定提交 | `7b0944645172` |
| 编译环境 | WSL2 / Ubuntu 22.04 |

> [!WARNING]
> 解锁 bootloader 会清除全部用户数据。刷写内核存在设备无法启动的风险。
> 开始前请备份数据，并准备好官方工厂镜像以便回退。

## 目录结构

```
.
├── README.md          # 本文件
├── LICENSE            # MIT
├── NOTICE.md          # 第三方代码与补丁来源声明
└── scripts/
    ├── 01_setup_env.sh          # 编译环境准备
    ├── 02_build_stock.sh        # 编译官方原版内核
    ├── 03_pack_boot.sh          # 打包 boot 镜像（字节级替换 + AVB footer 再生成）
    ├── 04_add_ksu.sh            # KernelSU 0.9.5（备选方案）
    ├── 05_add_wireguard.sh      # WireGuard（内核树自带实现）
    ├── 06_add_ksu_next_susfs.sh # KernelSU Next + SUSFS（最终方案）
    └── 07_build_susfs_module.sh # SUSFS 挂载模块打包
```

## 前置条件

- Windows 10/11 + WSL2（Ubuntu 22.04），磁盘空闲 30GB 以上；
- 已解锁 bootloader 的 Pixel 5；
- 官方工厂镜像 `redfin-up1a.231105.001.b2-factory-*.zip`（提供 `boot.img`，救砖时使用）。

## 快速开始

```bash
# 0. 将脚本复制到 WSL 并去除可能的 CRLF
cd /mnt/e/pixel5_kernel/scripts
mkdir -p ~/scripts && cp *.sh ~/scripts/ && cd ~/scripts
sed -i 's/\r$//' *.sh && chmod +x *.sh

# 1. 环境准备
./01_setup_env.sh

# 2. 编译官方原版内核并验证（可选，用于验证编译管线）
./02_build_stock.sh ~/pixel5

# 3. 编译最终方案：KernelSU Next + SUSFS
./06_add_ksu_next_susfs.sh ~/pixel5

# 4. 叠加 WireGuard
./05_add_wireguard.sh ~/pixel5

# 5. 打包 boot 镜像
./03_pack_boot.sh <工厂镜像boot.img> ~/pixel5/dist_next/Image.lz4 boot_next.img

# 6. 打包 SUSFS 挂载模块（刷入并确认内核工作后）
./07_build_susfs_module.sh ~/pixel5
```

刷机流程：

```powershell
# 无损试启（不写入分区）
fastboot boot boot_next.img
# 确认能进入系统后正式刷入
fastboot flash boot boot_next.img
fastboot reboot
```

## 脚本说明

| 脚本 | 功能 |
| --- | --- |
| `01_setup_env.sh` | 安装编译依赖与 repo 工具；配置 TUNA 镜像加速 |
| `02_build_stock.sh` | 同步 `android-msm-redbull-4.19-android14-qpr3` 分支，锁定提交 `7b0944645172`，编译官方原版内核 |
| `03_pack_boot.sh` | 打包 boot 镜像。默认 `full` 模式：字节级替换内核（官方 header 原封不动）+ 基于官方 footer 元数据用 testkey 重新生成 AVB footer；兼容 `footer` / `vbmeta` 模式 |
| `04_add_ksu.sh` | 移植 KernelSU v0.9.5（非 GKI 手动 hook 模式），备选方案 |
| `05_add_wireguard.sh` | 开启内核树自带的 WireGuard（`CONFIG_WIREGUARD=y`）；自动识别 04/06 两种构建管线 |
| `06_add_ksu_next_susfs.sh` | 复刻社区验证配方：KernelSU Next（锁定提交）+ SUSFS 1.5.5，含 5 个补丁、完整 stock 配置导出、`.scmversion` 版本串固定 |
| `07_build_susfs_module.sh` | 静态编译 `ksu_susfs` 并打包为挂载式模块 zip |

## 版本锁定

`06_add_ksu_next_susfs.sh` 使用的组件版本均已锁定（复刻自
[7WayneLee/pixel5-kernelsu-next](https://github.com/7WayneLee/pixel5-kernelsu-next)
在相同固件上验证过的配方）：

| 组件 | 锁定版本 |
| --- | --- |
| KSU-Next 提交 | `8869bd768d6650198810f2395c2762fabefc8557`（UAPI 5，33306） |
| SUSFS | `simonpunk/susfs4ksu` `kernel-4.19` @ `001e69919...`（v1.5.5，NON-GKI） |
| Manager | versionCode 33323（UAPI 5 构建） |
| 基础配置 | 官方完整 `.config` 导出（`redfin-stock.config`） |

## AVB 校验处理

刷写自编译内核前需处理 AVB 校验，两种方式择一：

1. **footer 标记方式**：打包时写入 `VERIFICATION_DISABLED` 标志（`--flags 2`）并使用自签密钥签名（`03_pack_boot.sh` 的 `footer` 模式），不改动 vbmeta 分区；
2. **vbmeta 方式**：刷入一次禁用校验的 vbmeta：

   ```powershell
   fastboot flash vbmeta --disable-verification vbmeta.img
   ```

## 验证与回退

验证顺序：正常开机 → Manager 工作 → `adb shell su` 返回 root →
SUSFS 模块 `status.txt` 显示配置已应用 → `ls /sys/module/wireguard` 有输出。

回退：`fastboot flash boot <此前可用的boot.img>`，数据不受影响。
Pixel 5 为 A/B 分区设备，另一槽位保留原系统，可作最终保险。

## 问题速查

完整的问题记录（14 项，含机制分析）见配套博文：
[《Pixel 5 Android 14 内核编译与 KernelSU Next、SUSFS、WireGuard 移植记录》](https://blog.xkwngs.com/posts/pixel5-a14-kernel-kernelsu-next-susfs-wireguard/)。

## 成果展示

<p align="center">
  <img src="./assets/kernel-version.png" alt="系统内核版本" width="280" />
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="./assets/ksu-next.png" alt="KernelSU Next 界面" width="280" />
</p>

## 许可证与致谢

- 本仓库脚本以 MIT 许可证发布，见 [LICENSE](LICENSE)；
- `03_pack_boot.sh` 中字节级替换与 AVB footer 再生成逻辑改编自
  7WayneLee/pixel5-kernelsu-next（MIT License），声明见 [NOTICE.md](NOTICE.md)；
- 构建过程中下载使用的 KernelSU、KernelSU-Next、susfs4ksu、WireGuard、
  Google 官方内核源码等第三方组件，版权归各自所有者，遵循各自许可证。
