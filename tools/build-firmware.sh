#!/bin/sh
# Build the MU300 ImmortalWrt firmware directory: the ImmortalWrt rootfs tarball,
# the Linux 6.18 kernel artifacts and boot image, and the desktop installer payload.
# No module or archive packaging format is produced.
#
# Usage: MU300_INPUTS=work tools/build-firmware.sh [OUT_DIR]
# Inputs (user-supplied, under MU300_INPUTS, default $TOP/work):
#   dumps/boot_a.img  dumps/misc-head.bin  busybox
#   firmware/  android-subset/  android-gpu-subset/ (optional)
#   tools/logdw/logdw  tools/bt-init/mu300-bt-init  tools/keys/mu300-keys  tools/atd-io/mu300-atd-io
#   tools/gpu/cltest (optional)
# Kernel: $MU300_UPSTREAM_OUT (default upstream/out) from upstream/build.sh + build-modules.sh
#         for Linux 6.18 (Image, ums9620-mu300.dtb, kernel.config, modules/ and checksums).
# Output: OUT_DIR (default $TOP/<package_name>) with:
#   mu300-immortalwrt.tar.gz  boot-linux.img  busybox  rootfs-critical.sha256  rootfs.requirements
#   kernel/ (Image, Image.lk, dtb, config, modules, checksums)  desktop/  tools/  ImmortalWrt-Installer*
umask 022
set -eu
TOP=$(cd "$(dirname "$0")/.." && pwd)
IN=${MU300_INPUTS:-$TOP/work}
KERNEL=${MU300_KERNEL:-6.18}
[ "$KERNEL" = 6.18 ] || { echo "unsupported kernel: $KERNEL (this firmware is Linux 6.18 only)" >&2; exit 1; }
UO=${MU300_UPSTREAM_OUT:-$TOP/upstream/out}
PLUGIN=${MU300_LUCI_PLUGIN_SRC:-$TOP/immortalwrt/luci-app-mu300}
PACKAGE_WORK=${MU300_PACKAGE_WORK:-$TOP/work}
DESKTOP=${MU300_DESKTOP_INSTALLER:-1}
DESKTOP_TOOLS=${MU300_DESKTOP_TOOLS:-$TOP/work/desktop-tools}
[ -s "$PLUGIN/Makefile" ] || { echo "standalone LuCI plugin missing: $PLUGIN (set MU300_LUCI_PLUGIN_SRC)" >&2; exit 1; }
# The rootfs build requires the Bluetooth decoder artifacts registered in
# tools/build-layout.json; derive the default path from that layout.
if [ -z "${UNISOC_BLUETOOTH_DECODER:-}" ]; then
    UNISOC_BLUETOOTH_DECODER=$(python3 - "$TOP" <<'PY'
import json, os, sys
from pathlib import Path
top = Path(sys.argv[1])
data = json.loads((top/'tools/build-layout.json').read_text(encoding='utf-8'))
workspace = (os.environ.get('IMMORTALWRT_BUILD_WORKSPACE') or os.environ.get('UNISOC_WORKSPACE')
             or str(Path.home()/'immortalwrt-build'))
print(data['bluetooth_decoder'].format(workspace=workspace, repo=str(top)))
PY
)
    export UNISOC_BLUETOOTH_DECODER
fi
[ -s "$UNISOC_BLUETOOTH_DECODER/BUILD.json" ] || {
    echo "Bluetooth decoder artifacts missing: $UNISOC_BLUETOOTH_DECODER (build with tools/ble-decoder/build.py or set UNISOC_BLUETOOTH_DECODER)" >&2
    exit 1
}
mkdir -p "$PACKAGE_WORK"
PACKAGE_WORK=$(cd "$PACKAGE_WORK" && pwd)

# The device's own dumps and runtime are required; the image cannot be built without them.
for f in dumps/boot_a.img dumps/misc-head.bin busybox tools/logdw/logdw; do
    [ -s "$IN/$f" ] || { echo "missing $IN/$f" >&2; exit 1; }
done
for f in firmware android-subset tools/bt-init/mu300-bt-init tools/keys/mu300-keys tools/atd-io/mu300-atd-io; do
    [ -e "$IN/$f" ] || { echo "required device input missing: $IN/$f" >&2; exit 1; }
done
python3 "$TOP/tools/atd-io/artifact.py" check "$IN/tools/atd-io/mu300-atd-io"
python3 "$TOP/tools/atd-io/artifact.py" check "$IN/tools/keys/mu300-keys" "$TOP/tools/keys/mu300-keys.c"
python3 "$TOP/tools/atd-io/artifact.py" check "$IN/tools/bt-init/mu300-bt-init" "$TOP/tools/bt-init/mu300-bt-init.c"
file "$IN/tools/keys/mu300-keys" | grep -q 'ELF 64-bit.*ARM aarch64' || {
    echo "mu300-keys must be an AArch64 executable" >&2; exit 1;
}
grep -aq 'bq256xx-charger/online' "$IN/tools/keys/mu300-keys" || {
    echo 'mu300-keys is stale: rebuild tools/keys/mu300-keys.c with charger-event support' >&2; exit 1;
}
if [ "$DESKTOP" = 1 ]; then
    [ -s "$DESKTOP_TOOLS/lib/ld-musl-aarch64.so.1" ] || {
        echo "desktop maintenance tools missing: $DESKTOP_TOOLS (set MU300_DESKTOP_TOOLS or MU300_DESKTOP_INSTALLER=0)" >&2; exit 1;
    }
fi

# Kernel build output: Linux 6.18 only, with the complete mainline module set.
for f in Image ums9620-mu300.dtb kernel.config modules.builtin modules.builtin.modinfo \
         kernel.sha256 modules.sha256 modules.in-tree; do
    [ -s "$UO/$f" ] || { echo "missing Linux $KERNEL kernel artifact: $UO/$f (run upstream/build.sh + build-modules.sh)" >&2; exit 1; }
done
ls "$UO"/modules/*.ko >/dev/null 2>&1 || { echo "no kernel modules in $UO/modules; run upstream/build-modules.sh" >&2; exit 1; }
python3 "$TOP/upstream/check-container-support.py" "$UO"
grep -qx 'CONFIG_LEDS_AW9523B=y' "$UO/kernel.config" || {
    echo 'Shared F50/V50 firmware requires built-in AW9523B support; rebuild the kernel before packaging' >&2
    exit 1
}
rel=$(strings "$UO/Image" | sed -n 's/^Linux version \([^ ]*\) .*/\1/p' | head -n1)
case $rel in 6.18.*) ;; *) echo "$UO is kernel '$rel', expected 6.18.x" >&2; exit 1 ;; esac
for m in $(cat "$TOP/upstream/module-order.txt"); do
    [ -s "$UO/modules/$m" ] || { echo "missing $KERNEL boot module $m" >&2; exit 1; }
done
if grep -qx 'CONFIG_ARM_SPRD_CPUFREQ_V2=m' "$UO/kernel.config"; then
    cpu_ko=$UO/modules/sprd-cpufreq-v2-driver.ko
    [ -s "$cpu_ko" ] || { echo 'CPU voltage module missing; run build-modules.sh' >&2; exit 1; }
    for feature in voltage_offset_uv scaling_voltage_table scaling_voltage_offset scaling_voltage_domain; do
        strings "$cpu_ko" | grep -F "$feature" >/dev/null || {
            echo "CPU module lacks $feature; rebuild modules before packaging" >&2; exit 1;
        }
    done
fi
for m in "$UO"/modules/*.ko; do
    v=$(strings "$m" | sed -n 's/^vermagic=\([^ ]*\) .*/\1/p' | head -n1)
    [ "$v" = "$rel" ] || { echo "$m is built for '$v', Image is '$rel'" >&2; exit 1; }
done
# Matching vermagic does not prove that the wireless source fixes reached the
# built binaries; refuse a stale module instead of shipping it.
for wireless_driver in sprd_wlan_combo wcn_bsp mu300_thermal; do
    wireless_module=$UO/modules/$wireless_driver.ko
    [ -s "$wireless_module" ] || { echo "missing $wireless_module" >&2; exit 1; }
    if [ -n "$(find "$TOP/upstream/modules/$wireless_driver" -type f -newer "$wireless_module" -print -quit)" ]; then
        echo "$wireless_driver source is newer than $wireless_module; rebuild it for $rel" >&2
        exit 1
    fi
done

RELEASE_JSON=$PACKAGE_WORK/release-$KERNEL.json
WRT_VER=${MU300_WRT_VER:-25.12.2}
if [ -n "${MU300_VERSION:-}" ]; then
    VERSION=$(python3 "$TOP/tools/release-identity.py" --profile mu300 --kernel "$rel" --immortalwrt "$WRT_VER" --version "$MU300_VERSION" --output "$RELEASE_JSON" --field image_version)
else
    VERSION=$(python3 "$TOP/tools/release-identity.py" --profile mu300 --kernel "$rel" --immortalwrt "$WRT_VER" --output "$RELEASE_JSON" --field image_version)
fi
PACKAGE_NAME=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["package_name"])' "$RELEASE_JSON")
OUT=${1:-$TOP/$PACKAGE_NAME}
case $OUT in /*) ;; *) OUT=$TOP/$OUT ;; esac
OUT=$(python3 -c 'import os,sys; print(os.path.abspath(sys.argv[1]))' "$OUT")
if [ -e "$OUT" ]; then
    echo "output directory already exists; choose a new one: $OUT" >&2; exit 1
fi
mkdir -p "$(dirname "$OUT")"
STAGE=$(mktemp -d "$(dirname "$OUT")/.firmware-stage.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT

echo "==> ImmortalWrt rootfs ($rel modules included)"
MU300_GPU=0 MU300_INPUTS="$IN" MU300_MAINLINE_OUT="$UO" MU300_LUCI_PLUGIN_SRC="$PLUGIN" \
  MU300_VERSION="$VERSION" MU300_RELEASE_JSON="$RELEASE_JSON" MU300_ROOTFS_OUT_DIR="$STAGE" \
  sh "$TOP/immortalwrt/build-rootfs.sh" mu300-immortalwrt-rootfs.tar.gz
mv "$STAGE/mu300-immortalwrt-rootfs.tar.gz" "$STAGE/mu300-immortalwrt.tar.gz"
# List once: re-reading the same compressed image per file costs minutes.
ROOTFS_LIST=$PACKAGE_WORK/rootfs-contents.txt
tar -tzf "$STAGE/mu300-immortalwrt.tar.gz" > "$ROOTFS_LIST"
for f in ./usr/lib/unisoc-bluetooth/events.uc ./etc/init.d/unisoc-bluetooth ./usr/share/rpcd/acl.d/unisoc-bluetooth.json ./www/cgi-bin/unisoc-bluetooth-events \
    ./lib/netifd/proto/mu300cell.sh ./lib/netifd/proto/mu300cell-v6.sh ./sbin/block ./lib/libblkid-tiny.so \
    ./etc/init.d/fstab ./etc/mu300/block-mount.build-id ./opt/mu300/bin/mu300-atd-io ./opt/mu300/bin/mu300-modemd \
    ./usr/share/ucode/mu300/registration.uc ./usr/share/ucode/mu300/cellparse.uc ./opt/mu300/lib/modemd-service.sh ./opt/mu300/lib/sms-events.sh \
    ./opt/mu300/bin/mu300-sysd ./etc/rc.d/S95mu300-sysd ./opt/mu300/bin/mu300-keys ./opt/mu300/bin/mu300-bt-init \
    ./opt/mu300/bin/mu300-atd ./opt/mu300/bin/mu300-at ./opt/mu300/bin/mobile-data ./opt/mu300/bin/u30air-led-status \
    ./etc/hotplug.d/power_supply/70-mu300-led ./opt/mu300/bin/mu300-data-sim-u30 ./opt/mu300/bin/mu300-sim-u30 ./opt/mu300/bin/mu300-v50-sim \
    ./opt/mu300/lib/v50-card.sh ./opt/mu300/lib/network-led.sh ./opt/mu300/bin/mu300-charge-mode ./opt/mu300/bin/mu300-modem-coldboot \
    ./opt/mu300/bin/modem-loader-patch ./etc/rc.d/S09mu300-charge-mode ./opt/mu300/bin/mu300-user-packages ./etc/init.d/mu300-user-packages \
    ./etc/mu300/image-packages ./opt/mu300/lib/wifi-channels.sh ./usr/share/ucode/wifi/hostapd.uc ./lib/netifd/hostapd-unisoc.sh \
    ./usr/share/ucode/wifi/unisoc-sae.uc ./etc/mu300/wifi-sae.build-id ./usr/libexec/unisoc-boot-default ./usr/share/ucode/unisoc/boot-default.uc \
    ./opt/mu300/bin/mu300-next-boot ./opt/mu300/bin/mu300-usb ./opt/mu300/bin/v50-led-status ./opt/mu300/bin/mu300-platform-config \
    ./opt/mu300/bin/immortalwrt-board-check ./opt/mu300/bin/mu300-sim-env ./opt/mu300/bin/mu300-data-sim ./opt/mu300/bin/mu300-dual-radio \
    ./etc/init.d/mu300-post ./etc/init.d/mu300-atd ./etc/init.d/mu300-smsd ./opt/mu300/lib/sms-pool.sh \
    ./opt/mu300/lib/ndp-events.sh ./opt/mu300/lib/ndp-interface.sh ./opt/mu300/lib/data-events.sh ./opt/mu300/bin/mu300-smsd \
    ./opt/mu300/bin/mu300-sms ./etc/sysctl.d/99-mu300-console.conf ./usr/share/luci/menu.d/luci-app-mu300.json ./usr/share/rpcd/ucode/mu300rates.uc \
    ./usr/share/ucode/mu300/rates.uc ./www/luci-static/resources/mu300/buttons.js ./usr/libexec/unisoc-modem/buttons ./usr/libexec/unisoc-modem/buttons.py \
    ./www/luci-static/resources/view/mu300/home.js ./www/luci-static/resources/mu300/refresh.js ./www/luci-static/resources/view/mu300/settings.js ./www/luci-static/resources/mu300/product-form.js \
    ./usr/libexec/unisoc-modem/product-form ./usr/libexec/rpcd/unisoc-product-form ./usr/lib/lpac ./usr/share/unisoc-modem/lpac.json \
    ./usr/libexec/unisoc-modem/euicc ./usr/libexec/unisoc-modem/euicc-screen ./usr/libexec/unisoc-modem/euicc-progress.py ./usr/libexec/rpcd/unisoc-euicc \
    ./usr/share/licenses/unisoc-euicc/e5-esim-MIT ./usr/share/rpcd/acl.d/unisoc-euicc.json ./usr/share/luci/menu.d/unisoc-euicc.json ./www/luci-static/resources/view/mu300/euicc.js \
    ./www/luci-static/resources/mu300/vendor/jsQR.js ./usr/share/rpcd/acl.d/unisoc-product-form.json ./etc/init.d/mu300-vendor ./www/luci-static/resources/view/mu300/sms.css \
    ./usr/libexec/unisoc-modem/dashboard-rates ./usr/libexec/unisoc-modem/dashboard-network.sh ./usr/share/ucode/mu300/dash.uc ./usr/share/rpcd/ucode/mu300status.uc \
    ./opt/mu300/bin/mu300-service-cpus ./usr/share/ucode/mu300/service-cpus.uc ./opt/mu300/bin/wifi-ready ./lib/preinit/31_unisoc_fast_boot \
    ./lib/preinit/81_mu300_board_json ./usr/libexec/unisoc-modem/apn ./usr/libexec/unisoc-modem/apn.uc ./usr/libexec/unisoc-modem/apn-identity \
    ./etc/config/unisoc_apn ./www/luci-static/resources/view/mu300/apn.js ./usr/libexec/unisoc-modem/lock ./usr/libexec/unisoc-modem/boot-replay \
    ./usr/libexec/unisoc-modem/sim-scope.sh ./usr/libexec/unisoc-modem/lock-apply.sh ./usr/libexec/unisoc-modem/lock-jobs.sh ./usr/libexec/unisoc-modem/traffic \
    ./usr/libexec/unisoc-modem/traffic-policy ./usr/libexec/unisoc-modem/traffic-policy.uc ./usr/libexec/unisoc-modem/traffic-alert.uc ./usr/libexec/unisoc-modem/traffic-core.uc \
    ./usr/libexec/unisoc-modem/traffic-csv.uc ./usr/libexec/unisoc-modem/hotspot ./usr/libexec/unisoc-modem/hotspot.uc ./usr/libexec/unisoc-modem/wifi-sleep \
    ./usr/libexec/unisoc-modem/wifi-sleep.uc ./usr/libexec/unisoc-modem/wifi-sleep-input.uc ./etc/init.d/unisoc-wifi-sleep ./etc/rc.d/S97unisoc-wifi-sleep \
    ./etc/rc.d/K01unisoc-wifi-sleep ./usr/share/unisoc-wifi-sleep/keys ./www/luci-static/resources/mu300/wifi-sleep.js ./www/luci-static/resources/view/mu300/traffic.js \
    ./www/luci-static/resources/mu300/traffic-controls.js ./www/luci-static/resources/mu300/traffic-alert.js ./www/luci-static/resources/preload/unisoc-traffic-alert.js ./usr/share/rpcd/acl.d/unisoc-traffic-alert.json \
    ./www/luci-static/resources/mu300/traffic-csv.js ./etc/init.d/unisoc-traffic ./www/luci-static/resources/view/mu300/cpu.js ./etc/init.d/unisoc-cpu \
    ./www/luci-static/resources/mu300/auto-mode.js ./www/luci-static/resources/mu300/cpu-idle.js ./etc/init.d/unisoc-cpu-idle ./usr/libexec/rpcd/unisoc-cpu-idle \
    ./usr/libexec/unisoc-modem/cpu-idle ./usr/libexec/unisoc-modem/cpu-idle.uc ./etc/rc.d/S99unisoc-cpu-idle ./www/luci-static/resources/mu300/cpu-cores.js \
    ./etc/init.d/unisoc-cpu-cores ./usr/libexec/rpcd/unisoc-cpu-cores ./usr/libexec/unisoc-modem/cpu-cores ./usr/libexec/unisoc-modem/cpu-cores.uc \
    ./etc/rc.d/S99unisoc-cpu-cores ./usr/libexec/unisoc-modem/cpu ./usr/libexec/unisoc-modem/cpu.uc ./usr/libexec/unisoc-modem/cpu-thermal.uc \
    ./usr/libexec/unisoc-modem/cpu-voltage ./usr/libexec/unisoc-modem/cpu-voltage.uc ./opt/mu300/bin/cpu-voltage-platform ./opt/mu300/bin/sml-voltage-check \
    ./etc/init.d/mu300-cpu-driver ./etc/rc.d/S08mu300-cpu-driver ./etc/rc.d/K89unisoc-cpu ./usr/libexec/unisoc-modem/call-notify \
    ./usr/libexec/unisoc-modem/call-notify-events.uc ./usr/libexec/unisoc-modem/sms-forward ./usr/libexec/unisoc-modem/power-supply.sh ./usr/libexec/unisoc-modem/forward-template.uc \
    ./usr/libexec/unisoc-modem/forward-filter.uc ./www/luci-static/resources/view/mu300/forward.js ./etc/init.d/unisoc-sms-forward ./usr/libexec/unisoc-modem/data-sim \
    ./www/luci-static/resources/view/mu300/sim.js ./usr/libexec/unisoc-modem/operator.uc ./usr/libexec/unisoc-modem/refresh-config ./www/luci-static/resources/view/mu300/device.js \
    ./www/luci-static/resources/view/mu300/battery.js ./usr/share/ucode/mu300/battery-history.uc ./usr/share/unisoc-battery-history/profile.json ./usr/libexec/unisoc-modem/battery-history \
    ./etc/init.d/unisoc-battery-history ./etc/rc.d/S96unisoc-battery-history ./etc/rc.d/K12unisoc-battery-history ./usr/libexec/unisoc-modem/device-usb \
    ./etc/hotplug.d/net/90-unisoc-usb-host ./etc/hotplug.d/iface/90-unisoc-usb-host ./etc/hotplug.d/udc/90-unisoc-usb-gadget ./usr/lib/lua/luci/i18n/mu300.en.lmo \
    ./usr/lib/lua/luci/i18n/mu300.tr.lmo ./usr/lib/lua/luci/i18n/base.zh-cn.lmo ./usr/lib/lua/luci/i18n/firewall.zh-cn.lmo ./usr/lib/lua/luci/i18n/package-manager.zh-cn.lmo \
    ./usr/libexec/unisoc-modem/network-performance ./usr/libexec/unisoc-modem/network-performance.uc ./usr/libexec/rpcd/unisoc-network-performance ./etc/init.d/unisoc-network-performance \
    ./etc/rc.d/S19unisoc-network-performance ./www/luci-static/resources/mu300/network-performance.js ./usr/share/rpcd/acl.d/unisoc-network-performance.json ./etc/init.d/unisoc-modem-ui \
    ./etc/rc.d/S95unisoc-modem-ui; do
    grep -Fxq "$f" "$ROOTFS_LIST" || { echo "built rootfs missing required file: $f" >&2; exit 1; }
done
# The 6.18 module set is installed flat under /lib/modules/<vermagic>; the
# shared WLAN/BT/GPU drivers must be there for the modem, Wi-Fi and Mali GPU.
for m in sprd_wlan_combo.ko wcn_bsp.ko sprdbt_tty.ko mali_kbase.ko; do
    grep -Fxq "./lib/modules/$rel/$m" "$ROOTFS_LIST" || {
        echo "built rootfs missing $rel module $m" >&2; exit 1;
    }
done

echo "==> Linux $rel kernel artifacts and boot image"
mkdir -p "$STAGE/kernel/modules"
cp "$UO/Image" "$STAGE/kernel/Image"
python3 "$TOP/upstream/wrap-image.py" "$UO/Image" "$STAGE/kernel/Image.lk"
cp "$UO/ums9620-mu300.dtb" "$STAGE/kernel/ums9620-mu300.dtb"
cp "$UO/kernel.config" "$UO/kernel.sha256" "$UO/modules.sha256" "$UO/modules.in-tree" \
   "$UO/modules.builtin" "$UO/modules.builtin.modinfo" "$STAGE/kernel/"
cp "$UO"/modules/*.ko "$STAGE/kernel/modules/"
cp "$IN/busybox" "$STAGE/busybox"
python3 "$TOP/boot/build-boot-image.py" \
  --stock-boot "$IN/dumps/boot_a.img" --misc-head "$IN/dumps/misc-head.bin" \
  --kernel "$STAGE/kernel/Image.lk" --modules "$UO/modules" --module-order "$TOP/upstream/module-order.txt" \
  --init "$TOP/boot/init" --busybox "$IN/busybox" --logdw "$IN/tools/logdw/logdw" \
  --ueventd-perms "$TOP/android-vendor/ueventd-perms.sh" \
  --android-subset "$IN/android-subset" --out "$STAGE/boot-linux.img"

# Validate the rootfs tarball and write the install/update requirement files.
python3 "$TOP/tools/firmware-manifest.py" "$STAGE"

if [ "$DESKTOP" = 1 ]; then
    python3 "$TOP/desktop/package.py" --stage "$STAGE" --tools "$DESKTOP_TOOLS" \
      --kernel "$KERNEL" --kernel-release "$rel" --release-json "$RELEASE_JSON"
fi

mv "$STAGE" "$OUT"
trap - 0
echo "built firmware directory: $OUT (kernel $rel, version $VERSION)"
