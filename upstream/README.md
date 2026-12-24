# MU300 mainline 内核（Linux 6.18.71）

面向中兴 F50 / MU300（Unisoc UMS9620）的 mainline Linux 6.18.71：完整的 8 核 CPU（4×A55、4×A76）、eMMC、
USB NCM + ACM、5 GHz 热点、蓝牙、支持移动数据（上下行）的 modem、短信、VPN、Mali GPU、
温控/调频、PMIC 看门狗以及重启。

本内核树是仓库中 ImmortalWrt 25.12.2 固件的内核部分，仅支持 Linux 6.18
（不包含 vendor 5.4，也不包含 7.x）。

## 构建

构建在容器中运行（默认使用 podman；使用 Docker 时设置 `CONTAINER_ENGINE=docker`）：

```sh
podman build -t mu300-mainline-build -f upstream/Dockerfile upstream
podman volume create mu300-mainline
podman run --rm --network=host -v mu300-mainline:/src -v "$PWD/upstream":/work \
  mu300-mainline-build bash /work/build.sh
podman run --rm --network=host -v mu300-mainline:/src -v "$PWD/upstream":/work \
  mu300-mainline-build bash /work/build-modules.sh
```

`KV` 默认为 6.18.71。第一步会把 `linux-6.18.71.tar.xz` 拉取到 volume，并按 kernel.org 的 sha256sums 校验。
产物位于 `upstream/out/`：

- `Image` — 供 LK 使用的内核（构建启动镜像时，`wrap-image.py` 会添加 0x80200000 分支桩）
- `ums9620-mu300.dtb`
- `modules/*.ko`（树内和 vendor 模块，扁平存放）、`modules.builtin`、`modules.builtin.modinfo`
- `kernel.config`、`kernel.sha256`、`modules.sha256`、`modules.in-tree`

任何静默偏移都会让构建停止：补丁既不能应用也未处于已应用状态、Kconfig 不接受某个配置项
（除非列在 `config-ignored.txt` 中）、port 修改的锚点发生移动，或模块 vermagic 与内核不匹配。

## 目录结构

- `port/` — 从 Unisoc 5.4 树移植的驱动；`port/install.py` 会复制它们并挂接 Makefile/Kconfig
  条目（幂等；每次修改后都会检查）。
- `patches/` — `*.patch` 适用于所有 6.18 内核，`patches/6.18/` 仅适用于 6.18。`build.sh` 在 port 之后按名称
  顺序应用它们；补丁必须能应用或已经应用。
- `modules/` — 树外模块（WCN、蓝牙、modem、PMIC 看门狗、Mali、thermal 等）。
- `dts/ums9620-mu300.dts` 和 `mu300-mainline.config` — 设备树和内核配置片段（与
  allnoconfig 合并）。
- `module-order.txt` — 早期启动 ramdisk 加载的模块。

## 启动方式

* **设备树：** `vendor_boot` 中的原厂 vendor DTB 原样使用；mainline 使用标准节点
  （cpus、psci、GIC、timer、memory、reserved-memory、ramoops、ADI）。
* **加载地址：** LK 会将内核复制到 0x80080000；`wrap-image.py` 会在前面添加分支桩，让 Image
  从 0x80200000 开始运行。
* **复位：** 在该固件上 PSCI SYSTEM_RESET 永不返回；`0001-spi-sprd-adi-add-UMS9620-restart.patch`
  为 `spi-sprd-adi` 添加 UMS9620/UMP9620 变体，并通过 PMIC 软件复位完成重启。
* **日志：** 控制台日志会保留在 ramoops 中（Android 上路径为 `/sys/fs/pstore/console-ramoops-0`）。

## 6.18.71 的变更

见 [patches/README.md](patches/README.md)：两个本地 `0025` USB 补丁已被 stable backports 取代，
并替换为一个 rndis 补丁；`0019` 的 hunk 已刷新；7.x 支持已移除。

许可证：内核代码与补丁保留原作者，遵循 GPL-2.0。
