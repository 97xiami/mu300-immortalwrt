# MU300 · ImmortalWrt

ZTE F50 / MU300、V50（MU3351）、U30 Air（MU5352）等 Unisoc UMS9620 设备运行
**ImmortalWrt 25.12.2** 的固件仓库，内核为 **Linux 6.18.71**。

本仓库只支持 ImmortalWrt，只构建 **rootfs + 内核**（以及启动镜像），不包含其它系统
（OpenWrt / Ubuntu / Arch 等）、其它内核（vendor 5.4 / 7.2），也不包含 Magisk 模块、
TF 卡 ZIP、OTA 差分包、Diff Studio 或发布包 ZIP 等打包格式。

## 支持机型

| 机型 | 型号标识 | 说明 |
| --- | --- | --- |
| **F50 / MU300** | F50 / MU300 | USB 供电 |
| **V50** | MU3351 | 含 AW9523B 指示灯、SIM 卡源 |
| **U30 Air / M3** | U30 Air / MU5352 | 电池、充电、NFC、Wi-Fi 休眠 |

只支持以上三种机型（U30 Pro / F50 Pro 不在本仓库范围内）。

## 内容

| 路径 | 说明 |
| --- | --- |
| `upstream/` | Linux 6.18.71 mainline 移植：补丁、驱动 port、内核配置、设备树、外置模块与构建脚本 |
| `immortalwrt/` | ImmortalWrt 25.12.2（armsr/armv8）rootfs 组装、overlay、`luci-app-mu300` 与定制包（uhttpd / hostapd / lpac / block-mount / iwinfo）构建 |
| `rootfs/overlay/` | 设备端 MU300 用户态（modem、Wi-Fi、蓝牙、SIM、短信等） |
| `boot/` | 启动镜像（`boot-linux.img`）生成与 initramfs |
| `desktop/` | 固件目录组装与设备端安装 / 更新逻辑（ADB、SSH） |
| `installer/` | Windows / Linux 安装器：安装、更新、卸载 |
| `tools/` | 构建与部署辅助脚本 |
| `android-vendor/` | 从设备提取 Android 用户态子集（modem / GPU / Wi-Fi 固件） |

## 构建（Linux 主机，podman）

容器步骤默认使用 podman；使用 Docker 时设置 `CONTAINER_ENGINE=docker`。

### 1. 内核 6.18.71

```sh
podman build -t mu300-mainline-build -f upstream/Dockerfile upstream
podman volume create mu300-mainline
podman run --rm --network=host -v mu300-mainline:/src -v "$PWD/upstream":/work \
  mu300-mainline-build bash /work/build.sh
podman run --rm --network=host -v mu300-mainline:/src -v "$PWD/upstream":/work \
  mu300-mainline-build bash /work/build-modules.sh
```

产物在 `upstream/out/`：`Image`、`ums9620-mu300.dtb`、`modules/`、`kernel.config` 及校验文件。

### 2. ImmortalWrt rootfs

```sh
MU300_MAINLINE_OUT="$PWD/upstream/out" sh immortalwrt/build-rootfs.sh mu300-immortalwrt-rootfs.tar.gz
```

脚本下载 ImmortalWrt 25.12.2 armsr/armv8 rootfs，安装 LuCI、`luci-app-mu300` 与 MU300 overlay，
并放入 6.18.71 的内核模块。这一步也会构建 uhttpd / hostapd / lpac / block-mount / iwinfo
这几个 ImmortalWrt 定制包（首次运行需要拉取 ImmortalWrt SDK 源码，较慢；之后命中缓存）。

`busybox` 是**必需输入**（静态 aarch64 完整版，例如 Ubuntu 24.04 `busybox-static` 1.36.1，
放在仓库根或 `MU300_INPUTS` 下）：设备侧 `mu300-ntpd` 与 toolkit 依赖它。其余设备输入
（`firmware/`、`android-subset/`、`tools/{logdw,bt-init,keys,atd-io,gpu}`）缺失时镜像照常生成，
只是没有对应功能。

### 3. 固件目录（启动镜像 + 安装器载荷）

设备 dump 与专有文件由用户自己从设备提取，放在 `work/`（`dumps/boot_a.img`、
`dumps/misc-head.bin`、`firmware/`、`android-subset/`、`busybox` 等，脚本会列出缺少的项；
其中 `busybox`、dump 与 `firmware/` 是必需的）：

```sh
MU300_INPUTS=work tools/build-firmware.sh out/
```

输出 `out/` 目录：`mu300-immortalwrt.tar.gz`（rootfs）、`boot-linux.img`（内核启动镜像）、
`busybox`、`kernel/`（Image / dtb / modules）、`desktop/`、`tools/` 与安装器可执行文件。

### 4. 安装器

```sh
python3 installer/build.py
```

在 Windows x64 或 Linux x86_64 上原生构建（需要 Python 3.12+、Node 22、Rust 1.90；Linux 另需
WebKitGTK），产物位于 `installer/artifacts/`（`windows/`、`linux-x64/`）。

本地只验证内核 / rootfs 时可设置 `IMMORTALWRT_GUI_OPTIONAL=1` 跳过安装器产物；只构建/携带单个平台的 GUI 时用 `IMMORTALWRT_GUI_PLATFORMS=linux-x64`（默认 Windows + Linux 两个平台）。

## 安装与更新

运行固件目录里的安装器，按提示连接已 root 的 Android 设备：

- 安装：写入 rootfs 与内核（启动镜像），保留 Android 分区；
- 更新：保留配置更新 rootfs / 内核；
- 卸载：恢复 Android 启动。

## 验证状态

已实际执行并通过：

- 内核 6.18.71：`Image` + `ums9620-mu300.dtb` + 213 个模块（vermagic 全为 `6.18.71`）；`check-container-support.py` / `audit-bundle.py` 通过。
- ImmortalWrt 25.12.2 rootfs：官方 armsr/armv8 rootfs + overlay + `luci-app-mu300` + 6.18.71 模块；定制包（uhttpd / hostapd / lpac / block-mount / iwinfo）用 ImmortalWrt 25.12.2 SDK 构建；`DISTRIB_ID='ImmortalWrt'`。
- 安装器：Python / Rust（`cargo check`）/ UI（`tsc`、`vitest`、`vite build`）测试通过；`--check`、`--check-boot`、`--check-rootfs` 通过。
- **U30 Air 实机（Android 13 + Magisk，ADB over TCP）**：`--reinstall-part` 安装到已有 `mu300root`（不动 GPT/Android/userdata，78 s），重启进入 ImmortalWrt 25.12.2 + Linux 6.18.71；`ubus call system board` 为 ImmortalWrt/6.18.71；`luci-app-mu300` 菜单/服务在运行；5 GHz AP 已起；模组注网（46011，CGACT）；随后 `mu300-next-boot android` 重启，Android 正常启动、`/data` 完好、分区未变（设备现停在 Android）。
- Linux 安装器 GUI 产物已用 `python3 installer/build.py` 实际构建（`artifacts/linux-x64/ImmortalWrt-Installer`、`tools/linux/adb`、`tools/linux/backend/immortalwrt-backend`）；Windows 产物需在 Windows x64 主机上用同一脚本构建。
- 未在真实设备上验证：V50 / F50 实机、GUI 安装器的 Windows 产物、安装器的更新/卸载实机流程。

## 来源

- 内核移植与设备用户态来自 [dikeckaan/mu300-linux](https://github.com/dikeckaan/mu300-linux)
  与 [kanoqwq/mu300-linux](https://github.com/kanoqwq/mu300-linux)（mainline 6.18 分支）。
- 安装器来自 [kanoqwq/openwrt-tools](https://github.com/kanoqwq/openwrt-tools)，
  已裁剪为 MU300 + Windows/Linux。
- `luci-app-mu300` 取自 mu300-linux 的 LuCI 包目录，按原样随 rootfs 安装。

许可证见 [LICENSE](LICENSE)（MIT；内核补丁与驱动按 GPL-2.0）。
