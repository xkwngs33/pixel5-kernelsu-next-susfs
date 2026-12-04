# NOTICE

本仓库包含或使用以下第三方代码与资源，版权归各自所有者所有。

## 已适配并内嵌的代码

### 7WayneLee/pixel5-kernelsu-next（MIT License）

`scripts/03_pack_boot.sh` 中字节级内核替换与 AVB footer 再生成的逻辑，改编自以下文件：

- `tools/avb_boot.py`
- `tools/common.py`
- `tools/vendor/testkey_rsa2048.pem`（公共 AOSP testkey，构建时下载）

来源：https://github.com/7WayneLee/pixel5-kernelsu-next

该仓库以 MIT 许可证发布。改编部分保留其许可证属性（MIT）。

## 构建时下载使用的补丁与源码

`scripts/06_add_ksu_next_susfs.sh` 在构建过程中从以下来源下载补丁、配置与源文件：

- 7WayneLee/pixel5-kernelsu-next 仓库中的 `patches/0001` ~ `0005`、
  `configs/redfin-stock.config`、`configs/susfs-4.19.config`、
  `patches/susfs-4.19/` 下的 SUSFS 文件
- KernelSU-Next：https://github.com/KernelSU-Next/KernelSU-Next（GPL）
- susfs4ksu：https://gitlab.com/simonpunk/susfs4ksu（GPL）
- KernelSU：https://github.com/tiann/KernelSU（GPL）
- WireGuard 相关：本项目仅启用内核树自带实现（Google 官方 msm 内核仓库）

上述组件不随本仓库分发，仅记录其锁定版本与获取方式，各按上游许可证使用。

## 官方内核源码

构建基于 Google 官方内核仓库：

- `https://android.googlesource.com/kernel/manifest`（分支 `android-msm-redbull-4.19-android14-qpr3`）
- `https://android.googlesource.com/kernel/msm`（提交 `7b0944645172`）
