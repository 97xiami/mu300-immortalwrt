# MU300 mainline kernel (Linux 6.18.71)

Mainline Linux 6.18.71 for the ZTE F50 / MU300 (Unisoc UMS9620): all 8 CPUs (4×A55, 4×A76), eMMC, USB NCM + ACM,
the 5 GHz hotspot, Bluetooth, the modem with mobile data (downlink and uplink), SMS, the VPN, the Mali GPU,
thermal/cpufreq, the PMIC watchdog and reboot.

This tree is the kernel half of the ImmortalWrt 25.12.2 firmware in this repository. Only Linux 6.18 is supported
(no vendor 5.4, no 7.x).

## Build

The build runs in a container (podman by default; `CONTAINER_ENGINE=docker` for Docker):

```sh
podman build -t mu300-mainline-build -f upstream/Dockerfile upstream
podman volume create mu300-mainline
podman run --rm --network=host -v mu300-mainline:/src -v "$PWD/upstream":/work \
  mu300-mainline-build bash /work/build.sh
podman run --rm --network=host -v mu300-mainline:/src -v "$PWD/upstream":/work \
  mu300-mainline-build bash /work/build-modules.sh
```

`KV` defaults to 6.18.71. The first step fetches `linux-6.18.71.tar.xz` into the volume and checks it against
kernel.org's sha256sums. Outputs in `upstream/out/`:

- `Image` — kernel for LK (`wrap-image.py` adds the 0x80200000 branch stub when the boot image is built)
- `ums9620-mu300.dtb`
- `modules/*.ko` (in-tree and vendor modules, flat), `modules.builtin`, `modules.builtin.modinfo`
- `kernel.config`, `kernel.sha256`, `modules.sha256`, `modules.in-tree`

The build stops on anything that drifts silently: a patch that neither applies nor is applied, a config option
Kconfig does not take (unless listed in `config-ignored.txt`), a port edit whose anchor moved, or a module whose
vermagic does not match the kernel.

## Layout

- `port/` — drivers ported from the Unisoc 5.4 tree; `port/install.py` copies them in and hooks up Makefile/Kconfig
  entries (idempotent; every edit is checked afterwards).
- `patches/` — `*.patch` apply to every 6.18 kernel, `patches/6.18/` only to 6.18. `build.sh` applies them in name
  order after the port; a patch must either apply or already be applied.
- `modules/` — out-of-tree modules (WCN, Bluetooth, modem, PMIC watchdog, Mali, thermal, ...).
- `dts/ums9620-mu300.dts` and `mu300-mainline.config` — device tree and kernel config fragment (merged with
  allnoconfig).
- `module-order.txt` — modules loaded by the early boot ramdisk.

## How it boots

* **Device tree:** the stock vendor DTB in `vendor_boot` is used unchanged; mainline uses the standard nodes
  (cpus, psci, GIC, timer, memory, reserved-memory, ramoops, ADI).
* **Load address:** LK copies the kernel to 0x80080000; `wrap-image.py` prepends a branch stub so the Image runs
  from 0x80200000.
* **Reset:** PSCI SYSTEM_RESET never returns on this firmware; `0001-spi-sprd-adi-add-UMS9620-restart.patch` adds
  the UMS9620/UMP9620 variant to `spi-sprd-adi` and resets through the PMIC software reset.
* **Logs:** the console survives in ramoops (`/sys/fs/pstore/console-ramoops-0` on Android).

## Changes for 6.18.71

See [patches/README.md](patches/README.md): the two local `0025` USB patches were superseded by stable backports
and replaced by one rndis patch, the `0019` hunk was refreshed, and 7.x support was removed.

License: kernel code and patches keep their original authors and GPL-2.0.
