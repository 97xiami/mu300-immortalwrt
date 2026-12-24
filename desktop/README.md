New installations use username `root` and password `root`. Updates preserve the existing password.
首次安装默认账号／密码为 `root`／`root`；保留配置更新沿用原密码。

User instructions: open **START-HERE.md** at the package root, then run **ImmortalWrt-Installer.exe** (Windows) or
**ImmortalWrt-Installer** (Linux). This document describes technical details.

# MU300 ImmortalWrt firmware directory

The firmware is a plain directory, not an archive. Its root holds the payload files
(`boot-linux.img`, `mu300-immortalwrt.tar.gz`, `busybox`, `rootfs-critical.sha256`,
`rootfs.requirements`), the Python fallback `ImmortalWrt-Installer.py`, the Windows/Linux GUI builds
(`ImmortalWrt-Installer.exe`, `ImmortalWrt-Installer`, `tools/`), the `desktop/` installer resources and its
`desktop/manifest.json`, the user guide `START-HERE.md`, technical notes in `docs/`, shortcut scripts in
`launchers/`, and the Linux 6.18 kernel artifacts in `kernel/`.

`desktop/manifest.json` is format 3: `payload` lists the five root payload checksums, `desktop` covers every
other file in the directory (including `desktop/files/boot/repair/*`, `kernel/**`, `tools/**` and the GUI
binaries), and `source` records the Python installer sources. There is no module or archive packaging format
in this flow.

| Launcher (.cmd for Windows, .sh for Linux) | Action |
| --- | --- |
| start-installer | Choose a method |
| install-to-userdata-image | EXPERIMENTAL plaintext userdata image; may damage Android F2FS |
| install-to-internal-storage | Independent `mu300root`; use unallocated internal storage first, otherwise offline userdata shrink |
| reinstall-internal-system | Erase and reinstall only existing `mu300root` |
| resume-internal-install | Continue after encrypted-data preparation and Android reset |
| switch-to-immortalwrt | Verify misc and restart into installed ImmortalWrt |
| update-immortalwrt | SSH upload, preserve settings/capacity, then reboot |

Windows uses `ImmortalWrt-Installer.exe`; Linux uses `ImmortalWrt-Installer` with `tools/linux/backend/immortalwrt-backend`
and `tools/linux/adb`. Without the GUI, the Python fallback (`ImmortalWrt-Installer.py`) needs Python 3.10+ and
`pip install paramiko lz4`; Unix launchers prefer the bundled Linux backend and fall back to Python. The `.sh`
launchers pass `--cli --package-root "$PWD"` to the backend. Prompts include English and Chinese.
Use `--serial SERIAL` when more than one Android is online.
At the end, the installer shows a final success, failure, cancellation or next-step status with elapsed time
and the next action. Interactive runs wait for Enter before exiting. A prepared offline-install stage is
explicitly marked as needing another step. `--no-pause` skips the wait for automation; `--pause` forces it even
with redirected input. Windows CMD shortcuts provide one closing prompt of their own, without a second
installer pause.

V50 is accepted only as the exact `V50` / `MU3351` product on `ums9620`.
It shares the F50 kernel family and LAN address; its AW9523B LED controller needs a kernel built with
`CONFIG_LEDS_AW9523B=y`. Historical preview images without that driver do not provide V50 lighting. Always
extract this device's own firmware. Its tested Android uses FBE. If GPT has enough unused space, installation
preserves encrypted Android data; otherwise it uses reset/resume.

`ImmortalWrt-Installer.py --check` verifies package files without accessing hardware.
`--check-boot` additionally builds trial desktop boots on the computer to check the repacker, boot-size limit
and unchanged kernel, also without device access. `--check-rootfs` tests temporary archive preparation without
accessing a device. `--check-resume` checks a connected Android and saved transaction without uploading
payloads or writing the device. Repair packages can resume older transactions when the boot, rootfs and
filesystem tool checksums match. Device, slot, partition geometry and the on-device token must still match. New
records also save a `package-manifest.json` beside `transaction.json` for portability.
`--probe --serial SERIAL` checks the connected Android's model, encryption, storage and binary DTB/A/B reads
without staging files or writing partitions. `--size 10` selects 10 GiB. `--host 192.168.77.1` selects U30Air
for updates. The installer never changes the computer's network or firewall settings. Hotspot keys use visible
input. Android image mounting resolves BusyBox's `/dev/loopN` to Android's real `/dev/block/loopN` before
attachment. Reboot requests use the ADB reboot service rather than waiting for a disconnecting root shell to
return an exit status.

## Storage and encryption

The desktop installer validates both GPT headers and tables against physical capacity, then measures
contiguous, 1 MiB aligned unallocated ranges. These are different from free space inside `/data`. When a range
fits the chosen size, it installs there without shrinking, formatting or resetting Android, including FBE/FDE
devices. GPT changes, userdata changes and encryption are separate decisions. `--probe` reports physical
capacity and usable GPT gaps without writes.

Free-space installation backs up GPT and both-slot boot-chain files first.
It writes a verified device-specific image through a bounded raw loop, grows ext4 to the full chosen capacity,
checks filesystem and file hashes, then commits the new GPT entry and verifies both copies. Existing entries and
userdata stay unchanged. Only after these checks does it write the opposite boot and select ImmortalWrt.
Android is not asked to reread its mounted disk's partition table; the new partition node appears after reboot.
Android Toybox's bounded losetup is required; BusyBox's unbounded version cannot be substituted.

Detected legacy raw ext4/F2FS systems at known MU300 offsets or gap starts are excluded from allocation.
Unallocated does not guarantee all bytes are empty: the confirmation warns that the selected raw range is
overwritten. Invalid or disagreeing GPT copies stop installation; the installer does not silently move the
backup GPT or widen its usable bounds. An existing `mu300root` still requires the reinstall/update action.
`--format-userdata` is rejected for a free-gap install.

Only when no suitable gap fits the selected size is userdata shrink considered.
Plaintext F2FS/ext4 uses the preserving workflow: verify a complete image with this device's runtime, stage it,
boot a desktop-only initramfs, check and shrink the unmounted filesystem, change GPT, write/read back the root,
and expand ext4 to the full partition by default. The initial 2 GiB image is not the installed capacity.
The first offline boot may take several minutes or longer, then reboots once into ImmortalWrt; keep power
connected. Offline operations print a two-second stage/elapsed heartbeat; copying also reports bytes. Progress is
exposed during that boot at `http://192.168.77.1:8089/progress.txt` (U30Air: `192.168.78.1`). USB networking must
be enabled to view it. No permanent polling service is added.

FBE/FDE or `--format-userdata` uses two stages. **Android userdata is erased.**
Stage one carries tools and a device-bound plan in the ramdisk; it never tries to decrypt/read `/data`. It
carves the root partition and asks stock Android recovery to format the smaller userdata. Finish fresh Android
setup, re-enable USB debugging and restore/grant root, then run `resume-internal-install`. CID, serial, Android
slot, geometry and the preparation token must match before writing the root. Firmware is extracted again from
the current Android. Resume records and pre-install GPT/misc/boot/both-slot boot-chain backups are stored on the
computer under `~/mu300-backups`. Use `--transaction FILE` to choose a record. Unknown encryption states stop a
preserving shrink.

Only the opposite boot slot and differing opposite-slot `uboot/sml/teecfg/trustos/vbmeta` are written, with
backups and readback checks. Current Android boot and NV/calibration are not overwritten. Deleting a root
partition or blindly restoring a GPT backup is not a rollback. Arbitrary partition editing is not offered.

## Updates

The computer initiates SSH uploads, avoiding inbound Windows firewall rules.
SSH keys are accepted per connection without a persistent host-key cache, so swapping devices at the same USB
management address does not block updates. Root-password authentication remains required. Updating uses MU300's
native mutex, config/account preservation, user-package migration and `immortalwrt.new`/`immortalwrt.old` swap.
The old directory remains for native rollback. Runtime firmware comes from the existing installation. A plain
filesystem view excludes live vendor device/proc mounts during copying. Root/boot checks precede slot
selection; boot failures attempt root and boot restoration. The persistent boot log and filesystem capacity are
preserved. Use a firmware directory for the same kernel family. Legacy eMMC hidden-area installs are also
supported after verifying the live ImmortalWrt container, its loop backing, ext4 identity, GPT boundaries and
boot-discovery offset. Updating preserves that layout and capacity; it does not create a partition or resize
Android. An unrecognized or inconsistent layout stops before uploading or writing.

## Building

The firmware directory is built by `tools/build-firmware.sh` (Linux host, podman by default via
`CONTAINER_ENGINE`; set `CONTAINER_ENGINE=docker` to use Docker). It runs `immortalwrt/build-rootfs.sh` for
`mu300-immortalwrt.tar.gz`, validates and copies the Linux 6.18 kernel artifacts from `MU300_UPSTREAM_OUT`
(default `upstream/out`: `Image`, `ums9620-mu300.dtb`, `kernel.config`, `modules/`, checksums) into `kernel/`,
wraps the kernel for LK and builds `boot-linux.img` with `boot/build-boot-image.py` from the user's own
`dumps/boot_a.img` and `dumps/misc-head.bin`, and then calls `desktop/package.py` to add the installer payload.

User-supplied inputs under `MU300_INPUTS` (default `work/`): `dumps/boot_a.img`, `dumps/misc-head.bin`,
`busybox`, `firmware/`, `android-subset/`, `tools/logdw/logdw`, `tools/bt-init/mu300-bt-init`,
`tools/keys/mu300-keys` and `tools/atd-io/mu300-atd-io`. The kernel build is the output of
`upstream/build.sh` and `upstream/build-modules.sh` for Linux 6.18.

`desktop/package.py --stage DIR --tools TOOL_ROOT --kernel 6.18 --kernel-release 6.18.71 --release-json FILE`
assembles `desktop/`, the launchers, the docs and `desktop/manifest.json` for an existing firmware staging
directory. `TOOL_ROOT` is the ARM64 maintenance tool root; required F2FS, e2fsprogs and ucode files are listed in
`prepare-tools.py`. ELF architecture and checksums are checked. These tools go only into the desktop boot
supplement. `MU300_DESKTOP_INSTALLER=0` builds the rootfs and boot image without the installer payload;
`IMMORTALWRT_GUI_OPTIONAL=1` skips the native GUI artifacts for local checks.

The native GUI builds are produced by `installer/build.py` on Windows (`installer/artifacts/windows`:
`ImmortalWrt-Installer.exe`, `tools/adb.exe`, `tools/AdbWinApi.dll`, `tools/AdbWinUsbApi.dll`,
`tools/backend/immortalwrt-backend.exe`) and on Linux x86_64 (`installer/artifacts/linux-x64`:
`ImmortalWrt-Installer`, `tools/linux/adb`, `tools/linux/backend/immortalwrt-backend`). `desktop/package.py` validates
each artifact's `build.json` (platform, source fingerprint, every file checksum and no unrecorded files) before
copying it; `IMMORTALWRT_GUI_ARTIFACT` and `IMMORTALWRT_GUI_LINUX_ARTIFACT` override the default artifact directories.

Hardware installation, especially stock-recovery reset/resume, still needs real MU300 validation before a
release.
