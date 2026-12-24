# ImmortalWrt Installer for ZTE F50 / MU300 (ImmortalWrt)

仅支持 ZTE F50 / V50 / U30 Air（MU300 系列）设备在 Windows 或 Linux 电脑上的 ImmortalWrt 安装、更新、卸载与空间维护。固件以普通目录提供（`desktop/manifest.json` format 3，根目录包含内核启动镜像、ImmortalWrt rootfs、busybox 与桌面文件）；不再支持 E5、U30 Pro/F50 Pro、macOS、Android 控制端、Magisk 模块、TF 卡安装、OTA/差异包或 ZIP 打包发布。

- 安装到独立内置分区、重装已有内置分区，或用实验性 userdata 镜像启动 rootfs + 内核；支持在线保数据缩容（F2FS）与离线后备方案。
- 从已安装的 ImmortalWrt 更新（SSH / 本机更新脚本），保留设置、容量与设备固件。
- 卸载内置系统并归还空间；没有原安装记录时按设备当前 GPT、启动镜像与系统标记核验；支持保数据扩容和需明确确认的格式化方案。
- 检查未分配 GPT 空间并扩容 Android userdata（ext4 / F2FS）。
- 已安装系统的临时启动与启动镜像修复；诊断日志、恢复记录导入导出。
- 使用 USB ADB、无线 ADB 或 SSH 与目标设备通信；目标设备需有可用 root。

## 支持的电脑

- Windows x64：使用安装包根目录的 `ImmortalWrt-Installer.exe`，无需另装 Python、Node 或 Rust。
- Linux x86_64：使用安装包根目录的 `ImmortalWrt-Installer`（ELF），命令行入口 `launchers/*.sh` 会优先使用随包后端 `tools/linux/backend/immortalwrt-backend`。
- 目标系统仅接受 `DISTRIB_ID='ImmortalWrt'`；设备内系统目录与启动选择标记为 `immortalwrt`。

使用说明见 [GUIDE.md](GUIDE.md)，协议见 [PROTOCOL.md](PROTOCOL.md)。

## 源码构建

Python 3.12+、Node 22、Rust 1.90。Linux 还需 GTK/WebKitGTK 构建依赖（Tauri 2）与 PyInstaller 所需工具。构建脚本按本机平台生成安装包运行目录，产物在 `artifacts/`，不提交到 Git。

```sh
python3 -m pip install -r requirements-build.txt
npm --prefix ui ci
npm --prefix ui run build
python3 build.py
```

`build.py` 在 Windows x64 或 Linux x86_64 原生构建：

- `artifacts/windows`：`ImmortalWrt-Installer.exe`、`tools/adb.exe`、`tools/backend/immortalwrt-backend.exe` 与 `build.json`
- `artifacts/linux-x64`：`ImmortalWrt-Installer`、`tools/linux/adb`、`tools/linux/backend/immortalwrt-backend` 与 `build.json`

运行时使用 `runtime/storage-mu300.sh`；不需要 E5 或 MU300 固件源码即可构建安装器。固件目录按 `desktop/manifest.json`（format 3）校验：`payload` 中的 `boot-linux.img`、`mu300-immortalwrt.tar.gz`、`busybox`、`rootfs-critical.sha256`、`rootfs.requirements`，以及 `desktop` 中所有桌面文件与 `desktop/files/boot/repair/*`。
