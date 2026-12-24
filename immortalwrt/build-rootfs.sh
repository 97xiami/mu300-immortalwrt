#!/bin/sh
# Build the MU300 ImmortalWrt 25.12.2 rootfs tarball (runs on the host; needs
# podman or docker with arm64 support; set CONTAINER_ENGINE=docker for Docker).
#   immortalwrt/build-rootfs.sh OUT.tar.gz
# Only ImmortalWrt is supported: the official armsr/armv8 rootfs of release 25.12.2.
# Inputs:
#   busybox (static, full, required: mu300-ntpd start probe and the helper applets)
#   MU300_MAINLINE_OUT/modules/*.ko  MU300_MAINLINE_OUT/modules.builtin*   (default: upstream/out)
#   firmware/  android-subset/  android-gpu-subset/  (optional)
#   tools/logdw/logdw  tools/bt-init/mu300-bt-init  tools/keys/mu300-keys  tools/gpu/cltest  (optional)
# VPN/proxy engines are never preinstalled, even when present in MU300_INPUTS.
#   The standalone LuCI plugin in immortalwrt/luci-app-mu300 is included by default.
set -eu
ENGINE=${CONTAINER_ENGINE:-podman}
VER=${MU300_WRT_VER:-25.12.2}
BASEURL=https://downloads.immortalwrt.org/releases
OUT=${1:-mu300-immortalwrt-$VER-rootfs.tar.gz}
TOP=$(cd "$(dirname "$0")/.." && pwd)
ROOTFS_DIR=${MU300_ROOTFS_OUT_DIR:-$TOP/immortalwrt}
mkdir -p "$ROOTFS_DIR"
ROOTFS_DIR=$(cd "$ROOTFS_DIR" && pwd)
# build inputs (out/, firmware/, android-subset/, tools binaries, busybox) may live outside the checkout
IN=${MU300_INPUTS:-$TOP}
MAINLINE=${MU300_MAINLINE_OUT:-$IN/upstream/out}
if [ -d "$MAINLINE/modules" ]; then
    python3 "$TOP/upstream/check-container-support.py" "$MAINLINE"
fi
for f in mu300cell.sh mu300cell-v6.sh; do
    [ -s "$TOP/immortalwrt/overlay/lib/netifd/proto/$f" ] || {
        echo "required cellular protocol helper missing: $f" >&2; exit 1;
    }
done
PLUGIN=${MU300_LUCI_PLUGIN_SRC:-$TOP/immortalwrt/luci-app-mu300}
if [ -n "$PLUGIN" ]; then
    PLUGIN=$(cd "$PLUGIN" && pwd)
    for f in Makefile root/usr/libexec/unisoc-modem/lock htdocs/luci-static/resources/view/mu300/home.js lmo/mu300.en.lmo lmo/mu300.tr.lmo; do
        [ -s "$PLUGIN/$f" ] || { echo "incomplete LuCI plugin: $PLUGIN/$f" >&2; exit 1; }
    done
fi
# Downloaded packages, SDK caches and the optional release.json live here.
mkdir -p "$TOP/work"
TARBALL=immortalwrt-$VER-armsr-armv8-rootfs.tar.gz
URL=$BASEURL/$VER/targets/armsr/armv8

# Stock block-mount probes /dev/sd* (including Unisoc diagnostic channels).
# Build/install the patched APK before exposing LuCI's Mount Points page.
BLOCK_APK=$TOP/work/block-mount-mu300.apk
sh "$TOP/immortalwrt/build-block-mount.sh" "$BLOCK_APK"
UHTTPD_APKS=${UNISOC_UHTTPD_APKS:-$(python3 "$TOP/immortalwrt/uhttpd-state.py" --path)}
UNISOC_WRT_VER="$VER" sh "$TOP/immortalwrt/build-uhttpd.sh" "$UHTTPD_APKS"
WIFI_APKS="$TOP/work/wifi-sae"
UNISOC_WRT_VER="$VER" sh "$TOP/immortalwrt/build-hostapd.sh" "$WIFI_APKS"
IWINFO_APKS=${UNISOC_IWINFO_APKS:-$TOP/work/iwinfo-ap-scan}
sh "$TOP/immortalwrt/build-iwinfo-ap-scan.sh" "$IWINFO_APKS"
LPAC_APKS=${UNISOC_LPAC_APKS:-$(python3 "$TOP/immortalwrt/lpac-state.py" --path)}
UNISOC_WRT_VER="$VER" sh "$TOP/immortalwrt/build-lpac.sh" "$LPAC_APKS"
BT_DECODER=${UNISOC_BLUETOOTH_DECODER:?Register bluetooth_decoder in tools/build-layout.json}
python3 "$TOP/tools/ble-decoder/build.py" --output "$BT_DECODER" --check

cd "$TOP"
if [ ! -f "immortalwrt/$TARBALL" ]; then
    curl -fL -o "immortalwrt/$TARBALL" "$URL/$TARBALL"
fi
hash_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1; fi
}
want=$(curl -fsL "$URL/sha256sums" | sed -n "s/^\([0-9a-f]*\) \*$TARBALL$/\1/p")
[ -n "$want" ] || { echo "no checksum published for $TARBALL" >&2; exit 1; }
[ "$(hash_of "immortalwrt/$TARBALL")" = "$want" ] || { echo "checksum mismatch for $TARBALL" >&2; exit 1; }
# Import each upstream rootfs once. Re-importing identical bytes creates another
# dangling image on every packaging run, even though the base has not changed.
base_image=mu300-immortalwrt-base:$VER
base_digest=$($ENGINE image inspect --format '{{ index .Config.Labels "org.immortalwrt.rootfs.sha256" }}' "$base_image" 2>/dev/null || true)
if [ "$base_digest" != "$want" ]; then
    case "$(basename "$ENGINE")" in
        docker) $ENGINE import --platform linux/arm64 \
                    --change "LABEL org.immortalwrt.rootfs.sha256=$want" \
                    "immortalwrt/$TARBALL" "$base_image" >/dev/null ;;
        *)      $ENGINE import --arch arm64 --os linux \
                    --change "LABEL org.immortalwrt.rootfs.sha256=$want" \
                    "immortalwrt/$TARBALL" "$base_image" >/dev/null ;;
    esac
fi
# ImmortalWrt ships an unsigned regulatory.db; this kernel requires the signed
# database (wens key). Take the signed pair from the pinned upstream
# wireless-regdb release that Ubuntu 26.04 also ships (2026.02.04).
REGDB_TAR=wireless-regdb-2026.02.04.tar.xz
REGDB_SHA=0ff48a5cd9e9cfe8e815a24e023734919e9a3b7ad2f039243ad121cf5aabf6c6
REGDB_CACHE=${MU300_REGDB_CACHE:-$TOP/work/$REGDB_TAR}
if [ ! -s "$REGDB_CACHE" ] || [ "$(hash_of "$REGDB_CACHE")" != "$REGDB_SHA" ]; then
    curl -fL --retry 3 -o "$REGDB_CACHE.part" \
        "https://www.kernel.org/pub/software/network/wireless-regdb/$REGDB_TAR"
    [ "$(hash_of "$REGDB_CACHE.part")" = "$REGDB_SHA" ] || {
        rm -f "$REGDB_CACHE.part"; echo "checksum mismatch for $REGDB_TAR" >&2; exit 1;
    }
    mv "$REGDB_CACHE.part" "$REGDB_CACHE"
fi
REGDB=$(mktemp -d)
tar -xJf "$REGDB_CACHE" -C "$REGDB" --strip-components=1 \
    "wireless-regdb-2026.02.04/regulatory.db" "wireless-regdb-2026.02.04/regulatory.db.p7s"
[ "$(hash_of "$REGDB/regulatory.db")" = 9d171281bfe7acc5d203007427f6075b704b7a48ff42ae25b9f490a0118fe7d2 ] || {
    echo "unexpected signed regulatory.db" >&2; exit 1;
}

opt() { [ -e "$IN/$1" ] && echo "-v $IN/$1:/in/$2:ro" || true; }
mainline_opt() { [ -e "$MAINLINE/$1" ] && echo "-v $MAINLINE/$1:/in/$2:ro" || true; }
plugin_opt() { [ -n "$PLUGIN" ] && echo "-v $PLUGIN:/in/luci-plugin:ro" || true; }

# The static full busybox is a runtime dependency: mu300-ntpd probes with its
# timeout applet and the helper wrappers use od/losetup/telnetd from it.
[ -s "$IN/busybox" ] || {
    echo "static busybox input missing: $IN/busybox (required by mu300-ntpd and the helper applets)" >&2
    exit 1
}
echo "  + busybox (required)"
# Kernel modules come only from the mainline kernel build (MU300_MAINLINE_OUT,
# default upstream/out); the old vendor 5.4 module directory is not used.
[ -d "$MAINLINE/modules" ] && echo "  + mainline modules: $MAINLINE/modules" \
    || echo "  - mainline modules: $MAINLINE/modules (missing: the image is built without kernel modules)"
# Other device inputs are optional: the image still boots without them, with
# the corresponding hardware support left out.
for o in firmware android-subset android-gpu-subset tools/logdw/logdw tools/bt-init/mu300-bt-init tools/keys/mu300-keys tools/atd-io/mu300-atd-io tools/gpu/cltest; do
    [ -e "$IN/$o" ] && echo "  + $o" || echo "  - $o   (missing: the image is built without it)"
done
SML_CHECK=$(python3 "$TOP/tools/sml-voltage/build.py")
MODEM_LOADER_PATCH=$(python3 "$TOP/tools/modem-loader/build.py")
# shellcheck disable=SC2046
$ENGINE run --rm --platform linux/arm64 --network=host \
  -v "${MU300_RELEASE_JSON:-$TOP/work}":/in/release.json:ro \
  -v "$SML_CHECK":/in/sml-voltage-check:ro \
  -v "$MODEM_LOADER_PATCH":/in/modem-loader-patch:ro \
  -v "$TOP/rootfs/overlay/opt/mu300":/in/opt-mu300:ro -v "$TOP/rootfs/overlay/usr/share/ucode/mu300":/in/ucode-mu300:ro -v "$TOP/immortalwrt/overlay":/in/overlay:ro \
  -v "$TOP/tools/stage-flow-offload.py":/in/stage-flow-offload.py:ro \
  -v "$TOP/tools/stage-ra-renew.py":/in/stage-ra-renew.py:ro \
  -v "$TOP/tools/stage-ntp.py":/in/stage-ntp.py:ro \
  -v "$TOP/tools/stage-package-manager.py":/in/stage-package-manager.py:ro \
  -v "$TOP/immortalwrt/upgrade-uhttpd.sh":/in/upgrade-uhttpd.sh:ro \
  -v "$TOP/tools/stage-bluetooth.py":/in/stage-bluetooth.py:ro \
  -v "$TOP/tools/ble-decoder":/in/ble-decoder-source:ro \
  -v "$BT_DECODER":/in/ble-decoder-artifacts:ro \
  -v "$TOP/immortalwrt/patches/wifi-scripts-no-dfs.patch":/in/wifi-scripts-no-dfs.patch:ro \
  $(opt firmware firmware) $(opt android-subset android-subset) $(opt android-gpu-subset android-gpu-subset) \
  $(opt tools/logdw/logdw logdw) $(opt tools/bt-init/mu300-bt-init bt-init) $(opt tools/keys/mu300-keys keys) $(opt tools/atd-io/mu300-atd-io atd-io) $(opt tools/gpu/cltest cltest) \
  $(opt busybox busybox) $(mainline_opt modules mainline-modules) $(plugin_opt) -v "$ROOTFS_DIR":/out -v "$REGDB":/in/regdb:ro \
  $(mainline_opt modules.builtin mainline-modules.builtin) $(mainline_opt modules.builtin.modinfo mainline-modules.builtin.modinfo) \
  -v "$BLOCK_APK":/in/block-mount-mu300.apk:ro \
  -v "$BLOCK_APK.build-id":/in/block-mount.build-id:ro \
  -v "$UHTTPD_APKS":/uhttpd-apks:ro \
    -v "$WIFI_APKS":/in/wifi-sae:ro \
  -v "$IWINFO_APKS":/in/iwinfo-ap-scan:ro \
    -v "$LPAC_APKS":/in/lpac:ro \
    -v "$TOP/immortalwrt":/in/euicc-source/immortalwrt:ro \
  -v "$TOP/immortalwrt/luci-app-mu300/root/usr/libexec/unisoc-modem/disable-stock-upgrade":/in/stock-upgrade-policy:ro \
  -e OUT="$(basename "$OUT")" -e MU300_VERSION="${MU300_VERSION:-dev}" mu300-immortalwrt-base:$VER /bin/sh -eu -c '
mkdir -p /var/lock /var/run /tmp
apk_retry() {
    apk_attempt=1
    while ! apk "$@"; do
        [ "$apk_attempt" -lt 3 ] || return 1
        apk_attempt=$((apk_attempt + 1))
        echo "Retrying apk download (attempt $apk_attempt/3)" >&2
    done
}
apk_retry update >/dev/null
sh /in/upgrade-uhttpd.sh /
# openssl-util: general TLS certificate inspection and maintenance tools;
# i2c-tools, gpiod-tools: mu300-usb (the charger of the U30 Air) and mu300-nfc (its NFC tag)
apk_retry add --allow-untrusted /in/wifi-sae/*.apk >/dev/null
apk_retry add --allow-untrusted /in/iwinfo-ap-scan/*.apk >/dev/null
# The cipher capability helper needs the section omitted by reduced iw builds.
apk_retry add dnsmasq-full iwinfo wireless-regdb iw-full bash ip-full coreutils-stty openssl-util curl ca-bundle msmtp luci-base \
    luci-i18n-base-zh-cn luci-i18n-firewall-zh-cn luci-i18n-package-manager-zh-cn \
    rpcd-mod-ucode ucode ucode-mod-fs ucode-mod-ubus ucode-mod-uci ucode-mod-uloop ucode-mod-nl80211 ucode-mod-rtnl ucode-mod-socket \
    i2c-tools gpiod-tools flock ttyd luci-app-ttyd luci-i18n-ttyd-zh-cn luci-i18n-ttyd-tr python3 python3-openssl \
    r8152-firmware bluez-daemon bluez-utils bluez-utils-extra dbus python3-cryptography python3-zeroconf >/dev/null
grep -qx "P:dnsmasq-full" /lib/apk/db/installed
! grep -qx "P:dnsmasq" /lib/apk/db/installed
apk_retry add --allow-untrusted /in/block-mount-mu300.apk >/dev/null
apk_retry add --allow-untrusted /in/lpac/lpac-2.3.0-r1001.apk >/dev/null
# The ImmortalWrt package feed moves; make sure it did not replace a locally
# built, reviewed APK with a newer stock build.
installed_version() {
    sed -n "/^P:$1\$/{n;s/^V://p;q;}" /lib/apk/db/installed
}
for spec in wpad-basic-mbedtls=2025.08.26~ca266cc2-r1001 hostapd-common=2025.08.26~ca266cc2-r1001 \
    wifi-scripts=1.0-r1001 libiwinfo20230701=2026.11.28~c67b30a5-r1001 \
    block-mount=2026.05.23~16718b6e-r100 lpac=2.3.0-r1001; do
    pkg=${spec%%=*}; want=${spec#*=}; have=$(installed_version "$pkg")
    [ "$have" = "$want" ] || {
        echo "unexpected $pkg version: ${have:-missing} (want $want; the ImmortalWrt feed replaced a locally built APK)" >&2
        exit 1
    }
done
sh /in/upgrade-uhttpd.sh / check
# MU300 images run services unjailed: the vendor 5.4 kernel could not run ujail
# (it dropped CAP_PERFMON) and the device setup was tested without it. Keep
# procd-ujail out so an upgrade does not silently change service confinement;
# procd-seccomp (required by ImmortalWrt base-files) is harmless on 6.18.
apk del procd-ujail >/dev/null 2>&1 || true
# Online firmware upgrades flash whole-disk armsr images: that would overwrite
# the eMMC, so remove the upgrade app, its Chinese translation (which otherwise
# keeps the app installed), the shared helper and owut.
apk del luci-i18n-attendedsysupgrade-zh-cn luci-app-attendedsysupgrade attendedsysupgrade-common owut >/dev/null 2>&1 || true
# Fail loudly if a future base image keeps one of them through a dependency.
for p in luci-app-attendedsysupgrade luci-i18n-attendedsysupgrade-zh-cn attendedsysupgrade-common owut procd-ujail luci-theme-aurora luci-app-aurora-config; do
    if grep -qx "P:$p" /lib/apk/db/installed; then
        echo "package that must not ship is installed: $p" >&2
        exit 1
    fi
done
R=/build/root; mkdir -p $R
# copy the live filesystem of this container (the ImmortalWrt rootfs plus packages), without runtime mounts
for e in /*; do
    case "$e" in /proc|/sys|/dev|/build|/in|/out|/tmp) continue ;; esac
    cp -a "$e" $R/
done
mkdir -p $R/proc $R/sys $R/dev $R/tmp $R/run $R/opt
# The container engine bind-mounts these three into the container, so the copy above picks up the build host versions:
# a resolv.conf pointing at the internal Docker DNS (which broke every lookup the device itself made), a hosts
# file with the container id, and a hostname that was the container id. Put the ImmortalWrt ones back.
# (no apostrophes in here: this whole block is one single-quoted argument to sh -c)
ln -sf /tmp/resolv.conf $R/etc/resolv.conf
printf "127.0.0.1\tlocalhost\n\n::1\tlocalhost ip6-localhost ip6-loopback\nff02::1\tip6-allnodes\nff02::2\tip6-allrouters\n" > $R/etc/hosts
printf "mu300\n" > $R/etc/hostname   # the real one comes from uci (etc/uci-defaults/90-mu300)
cp -a /in/opt-mu300 $R/opt/mu300
cp /in/sml-voltage-check $R/opt/mu300/bin/sml-voltage-check
chmod 0755 $R/opt/mu300/bin/sml-voltage-check
cp /in/modem-loader-patch $R/opt/mu300/bin/modem-loader-patch
chmod 0755 $R/opt/mu300/bin/modem-loader-patch
cp -a /in/overlay/. $R/
python3 /in/stage-ra-renew.py --root $R --overlay /in/overlay
# Do not retain the retired call helpers from an older base image.
rm -f $R/opt/mu300/bin/mu300-voice $R/opt/mu300/bin/mu300-audio-dsp
mkdir -p $R/usr/share/ucode/mu300
cp -a /in/ucode-mu300/. $R/usr/share/ucode/mu300/
chmod 0755 $R/etc/uci-defaults/95-disable-ap-uapsd
chmod 0755 $R/etc/init.d/unisoc-battery $R/etc/hotplug.d/power_supply/80-unisoc-battery
mkdir -p $R/etc/mu300
cp /in/block-mount.build-id $R/etc/mu300/block-mount.build-id
cp /in/wifi-sae/build-id $R/etc/mu300/wifi-sae.build-id
cp /in/wifi-sae/source-info $R/etc/mu300/wifi-sae.source-info
cp /in/iwinfo-ap-scan/build-id $R/etc/mu300/iwinfo-ap-scan.build-id
[ -s "$R/usr/lib/libiwinfo.so.20230701" ] || {
    echo "AP scan library missing from rootfs" >&2; exit 1;
}
for f in sbin/block lib/libblkid-tiny.so etc/init.d/fstab; do
    [ -s "$R/$f" ] || { echo "patched block-mount required file missing: $f" >&2; exit 1; }
done
chmod 0755 $R/opt/mu300/bin/cpu-voltage-platform $R/etc/init.d/mu300-cpu-driver
chmod 0755 $R/opt/mu300/bin/mu300-lowlatency $R/opt/mu300/bin/wifi-ready $R/opt/mu300/bin/mu300-service-cpus $R/etc/init.d/mu300-service-cpus
chmod 0755 $R/etc/init.d/mu300-sysd
chmod 0755 $R/opt/mu300/bin/mu300-modemd $R/opt/mu300/bin/mu300-sysd
for helper in mu300-data-sim-u30 mu300-sim-u30 u30air-led-status; do
    [ -s "$R/opt/mu300/bin/$helper" ] || { echo "missing U30 helper: $helper" >&2; exit 1; }
    chmod 0755 "$R/opt/mu300/bin/$helper"
done
chroot "$R" /bin/sh -c "command -v flock >/dev/null" || { echo "missing native SIM flock dependency" >&2; exit 1; }
# LED transactions require timed locking; the BusyBox applet has no -w option.
chroot "$R" /usr/bin/util-linux-flock --version >/dev/null || { echo "missing util-linux flock for LED transactions" >&2; exit 1; }
[ -s "$R/opt/mu300/lib/pdp-address.sh" ] || { echo "missing PDP address parser" >&2; exit 1; }
[ -s "$R/opt/mu300/lib/sms-pool.sh" ] || { echo "missing shared SMS pool library" >&2; exit 1; }
chmod 0755 $R/etc/hotplug.d/power_supply/70-mu300-led
chmod 0755 $R/opt/mu300/bin/mu300-platform-config
chmod 0755 $R/opt/mu300/bin/mu300-network-recovery $R/etc/init.d/mu300-network-recovery
chmod 0755 $R/etc/uci-defaults/92-mu300-uhttpd-key
chmod 0755 $R/opt/mu300/bin/v50-led-status
chmod 0755 $R/opt/mu300/bin/mu300-v50-sim
chmod 0755 $R/opt/mu300/bin/mu300-v50-card-pair
chmod 0755 $R/opt/mu300/bin/mu300-charge-mode $R/opt/mu300/bin/mu300-modem-coldboot $R/etc/init.d/mu300-charge-mode
chmod 0755 $R/opt/mu300/bin/immortalwrt-board-check
chmod 0755 $R/opt/mu300/bin/ra-deprecate $R/opt/mu300/bin/wcn-reopen
chmod 0755 $R/opt/mu300/bin/mu300-user-packages $R/etc/init.d/mu300-user-packages
# The stock ImmortalWrt theme (Bootstrap) is the LuCI default. The retired
# Aurora theme and its configuration app must not come back with the base image.
[ ! -e $R/www/luci-static/aurora ] || { echo "unexpected Aurora theme in the rootfs" >&2; exit 1; }
[ ! -e $R/usr/share/luci/menu.d/luci-app-aurora.json ] || { echo "unexpected Aurora config app in the rootfs" >&2; exit 1; }
grep -q "^DISTRIB_ID=.ImmortalWrt.$" $R/etc/openwrt_release || { echo "base image is not ImmortalWrt" >&2; exit 1; }
# Resolve bridge/VLAN ports and active zone L3 devices for the mainline kernel.
# No fixed SIPA index; preserve user software/hardware offload choices.
python3 /in/stage-flow-offload.py --root $R
apk_retry add patch >/dev/null
patch --batch --fuzz=0 -d $R -p1 -i /in/wifi-scripts-no-dfs.patch
grep -q "device_no_dfs(config);" $R/usr/share/ucode/wifi/hostapd.uc || { echo "wifi-scripts DFS patch not applied" >&2; exit 1; }
grep -q "device_chanlist_band(config);" $R/usr/share/ucode/wifi/hostapd.uc || { echo "wifi-scripts channel-list band patch not applied" >&2; exit 1; }
if [ -d /in/luci-plugin ]; then
    cp -a /in/luci-plugin/root/. $R/
    cp -a /in/luci-plugin/htdocs/. $R/www/
    chmod 0600 $R/etc/config/mu300-charge
    chmod 0755 $R/etc/init.d/unisoc-battery-history $R/usr/libexec/unisoc-modem/battery-history
    chmod 0755 $R/etc/init.d/mu300-charge $R/etc/hotplug.d/power_supply/75-mu300-charge $R/usr/libexec/rpcd/mu300-charge
    ucode $R/usr/libexec/unisoc-modem/disable-channel-analysis $R
    ucode $R/usr/libexec/unisoc-modem/limit-wifi-widths $R
    ucode $R/usr/libexec/unisoc-modem/filter-wifi-ciphers $R
    chmod 0755 $R/etc/init.d/unisoc-cpu $R/etc/init.d/unisoc-cpu-cores $R/usr/libexec/rpcd/unisoc-cpu-cores
    chmod 0755 $R/etc/init.d/unisoc-cpu-idle $R/usr/libexec/rpcd/unisoc-cpu-idle
    chmod 0755 $R/etc/init.d/unisoc-network-performance $R/usr/libexec/rpcd/unisoc-network-performance
    chmod 0755 $R/usr/libexec/rpcd/unisoc-nfc
    chmod 0755 $R/usr/libexec/rpcd/unisoc-euicc
    chmod 0755 $R/usr/libexec/rpcd/unisoc-product-form
    chmod 0755 $R/usr/libexec/rpcd/unisoc-roaming
    chmod 0600 $R/etc/config/unisoc_apn
    chmod 0755 $R/etc/init.d/unisoc-ttl $R/etc/hotplug.d/iface/92-unisoc-ttl $R/etc/hotplug.d/net/92-unisoc-ttl $R/etc/uci-defaults/98-unisoc-ttl
    chmod 0755 $R/etc/uci-defaults/97-unisoc-upgrade-policy $R/etc/uci-defaults/99-unisoc-wifi-widths
    chmod 0755 $R/etc/init.d/unisoc-modem-ui $R/etc/init.d/unisoc-sms-forward $R/etc/init.d/unisoc-traffic $R/etc/hotplug.d/net/90-unisoc-usb-host $R/etc/hotplug.d/iface/90-unisoc-usb-host $R/etc/hotplug.d/udc/90-unisoc-usb-gadget $R/usr/libexec/rpcd/mu300dash $R/usr/libexec/unisoc-modem/*
    # rpcd refuses world-writable plugins from a Windows bind mount.
    chmod 0644 $R/usr/share/rpcd/ucode/*.uc $R/usr/share/ucode/mu300/*.uc
    chroot "$R" /usr/bin/ucode -e "import * as dash from \"mu300.dash\"; import * as rates from \"mu300.rates\"; import * as placement from \"mu300.service-cpus\";"
    mkdir -p $R/usr/lib/lua/luci/i18n
    cp -a /in/luci-plugin/lmo/. $R/usr/lib/lua/luci/i18n/
    # Official Chinese language packages register zh_cn. The dashboard uses
    # Chinese source strings; source-tree staging still needs Turkish registration.
    uci -c $R/etc/config -q get luci.languages.tr >/dev/null || uci -c $R/etc/config set luci.languages.tr="Türkçe"
    uci -c $R/etc/config commit luci
fi
mv $R/sbin/sysupgrade $R/sbin/sysupgrade.immortalwrt && mv $R/usr/libexec/mu300-sysupgrade $R/sbin/sysupgrade
# Kernel modules come from the mainline build only; see the vermagic block below.
[ -d /in/firmware ] && { mkdir -p $R/lib/firmware; cp -a /in/firmware/. $R/lib/firmware/; }
# tools shared with the Ubuntu image look under /usr/lib/firmware (mu300-bt-init, for one); ImmortalWrt keeps
# firmware in /lib/firmware
mkdir -p $R/usr/lib && ln -sfn ../../lib/firmware $R/usr/lib/firmware
cp /in/regdb/regulatory.db /in/regdb/regulatory.db.p7s $R/lib/firmware/
if [ -d /in/android-subset ]; then
    mkdir -p $R/opt/mu300/android && cp -a /in/android-subset/. $R/opt/mu300/android/
    mv $R/opt/mu300/android/dev/__properties__ $R/opt/mu300/android/dev-properties && rmdir $R/opt/mu300/android/dev
fi
[ -d /in/android-gpu-subset ] && cp -a /in/android-gpu-subset/. $R/opt/mu300/android/
[ -e /in/cltest ] && { mkdir -p $R/opt/mu300/android/system/bin; cp /in/cltest $R/opt/mu300/android/system/bin/cltest; chmod 755 $R/opt/mu300/android/system/bin/cltest; }
[ -e /in/logdw ] && { cp /in/logdw $R/opt/mu300/bin/logdw; chmod 755 $R/opt/mu300/bin/logdw; }
[ -e /in/bt-init ] && { cp /in/bt-init $R/opt/mu300/bin/mu300-bt-init; chmod 755 $R/opt/mu300/bin/mu300-bt-init; }
[ -e /in/keys ] && { cp /in/keys $R/opt/mu300/bin/mu300-keys; chmod 755 $R/opt/mu300/bin/mu300-keys; }
[ -e /in/atd-io ] && { cp /in/atd-io $R/opt/mu300/bin/mu300-atd-io; chmod 755 $R/opt/mu300/bin/mu300-atd-io; }
# full static busybox for the tools ImmortalWrt busybox leaves out (od, timeout, mountpoint, losetup, rfkill, telnetd)
if [ -e /in/busybox ]; then
    cp /in/busybox $R/opt/mu300/bin/busybox; chmod 755 $R/opt/mu300/bin/busybox
    mkdir -p $R/opt/mu300/busybox-bin
    for a in od timeout losetup telnetd getty; do
        chroot $R /bin/sh -c "command -v $a" >/dev/null 2>&1 && continue
        ln -sf ../bin/busybox $R/opt/mu300/busybox-bin/$a
    done
fi
mkdir -p $R/etc/mu300
python3 /in/stage-ntp.py --root $R --overlay /in/overlay
python3 /in/stage-bluetooth.py --root $R --overlay /in/overlay --platform mu300-pcie --decoder-artifacts /in/ble-decoder-artifacts --decoder-sources /in/ble-decoder-source
printf "%s\n" "${MU300_VERSION:-dev}" > $R/etc/mu300/image-version
[ ! -f /in/release.json ] || cp /in/release.json $R/etc/mu300/release.json
# Record image packages so upgrades can restore only user additions.
(MU300_LIB=1; . $R/opt/mu300/bin/mu300-update; upk_manual $R immortalwrt) > $R/etc/mu300/image-packages
[ -s $R/etc/mu300/image-packages ] || { echo "missing image-packages" >&2; exit 1; }
# --- default-root-password begin ---
# PR #264: uhttpd creates a pair on the device, never in a shared image.
rm -f $R/etc/uhttpd.key $R/etc/uhttpd.crt
[ ! -e $R/etc/uhttpd.key ] || { echo "the image holds a TLS key" >&2; exit 1; }
# Fresh installs use root/root; account merging preserves passwords on updates.
root_hash="\$6\$mu300root\$O/wH3K.NhG6ZZOMSOTLlNNHv08B1RRcRsec0Xc54SuqhFhgPwmQUnxo782srY03f5mYk.Gv0qJ8JGfcrJvYKs."
grep -q "^root:" "$R/etc/shadow" || { echo "missing root account" >&2; exit 1; }
sed -i "s|^root:[^:]*:|root:$root_hash:|" "$R/etc/shadow"
unset root_hash
# --- default-root-password end ---
# enable the services (rc.common "enable" needs ubus, which is not running in the build container)
# accounts still those of the image until an installer or mu300-update puts the device ones in place
: > $R/etc/.mu300-accounts-from-image
for s in mu300-accounts mu300-cpu-driver mu300-service-cpus mu300-vendor mu300-charge-mode mu300-hw mu300-post mu300-toolkit mu300-atd mu300-network-recovery mu300-modem-log mu300-wifi-client mu300-sysd mu300-ndp mu300-smsd mu300-user-packages unisoc-battery ttyd unisoc-battery-history; do
    n=$(sed -n "s/^START=//p" $R/etc/init.d/$s)
    ln -sf ../init.d/$s $R/etc/rc.d/S$n$s
done
ln -sf ../init.d/unisoc-battery $R/etc/rc.d/K08unisoc-battery
ln -sf ../init.d/unisoc-battery-history $R/etc/rc.d/K12unisoc-battery-history
if [ -d /in/luci-plugin ]; then
    n=$(sed -n "s/^START=//p" $R/etc/init.d/unisoc-modem-ui)
    ln -sf ../init.d/unisoc-modem-ui $R/etc/rc.d/S$n"unisoc-modem-ui"
    n=$(sed -n "s/^START=//p" $R/etc/init.d/unisoc-sms-forward)
    ln -sf ../init.d/unisoc-sms-forward $R/etc/rc.d/S$n"unisoc-sms-forward"
    n=$(sed -n "s/^START=//p" $R/etc/init.d/unisoc-traffic)
    ln -sf ../init.d/unisoc-traffic $R/etc/rc.d/S$n"unisoc-traffic"
    ln -sf ../init.d/unisoc-ttl $R/etc/rc.d/S97unisoc-ttl
    ln -sf ../init.d/unisoc-traffic $R/etc/rc.d/K01unisoc-traffic
    chmod 0755 $R/etc/init.d/unisoc-wifi-sleep $R/etc/uci-defaults/98-unisoc-wifi-sleep
    ln -sf ../init.d/unisoc-wifi-sleep $R/etc/rc.d/S97unisoc-wifi-sleep
    ln -sf ../init.d/unisoc-wifi-sleep $R/etc/rc.d/K01unisoc-wifi-sleep
    ln -sf ../init.d/unisoc-cpu $R/etc/rc.d/S99unisoc-cpu
    ln -sf ../init.d/unisoc-cpu-cores $R/etc/rc.d/S99unisoc-cpu-cores
    ln -sf ../init.d/unisoc-cpu-idle $R/etc/rc.d/S99unisoc-cpu-idle
    ln -sf ../init.d/unisoc-network-performance $R/etc/rc.d/S19unisoc-network-performance
    ln -sf ../init.d/unisoc-cpu $R/etc/rc.d/K89unisoc-cpu
    ln -sf ../init.d/mu300-charge $R/etc/rc.d/S97mu300-charge
    ln -sf ../init.d/mu300-charge $R/etc/rc.d/K20mu300-charge
fi
# busybox PATH is /usr/sbin:/usr/bin:/sbin:/bin, so the commands go into /usr/bin
for c in mu300-toolkit mu300-next-boot mu300-os mu300-update mobile-data mu300-at mu300-sms led-status wifi-client mu300-ttl mu300-wifi-band mu300-led mu300-usb mu300-nfc mu300-user-packages; do ln -sf /opt/mu300/bin/$c $R/usr/bin/$c; done
# Config remnants of packages deliberately removed from our images must not return on upgrade.
rm -f $R/etc/config/attendedsysupgrade $R/etc/config/*.apk-new
# no kernel of its own: ImmortalWrt kmods (6.12) and grub are unused on this device
rm -rf $R/lib/modules/6.* $R/boot
# In-tree and vendor modules for the selected mainline kernel (upstream/).
if ls /in/mainline-modules/*.ko >/dev/null 2>&1; then
    # the release the modules were built for (their vermagic), not a version written down here
    krel=$(for f in /in/mainline-modules/*.ko; do tr "\0" "\n" < $f | sed -n "s/^vermagic=\([^ ]*\) .*/\1/p"; break; done)
    [ -n "$krel" ] && mkdir -p $R/lib/modules/$krel && cp /in/mainline-modules/*.ko $R/lib/modules/$krel/
    for f in modules.builtin modules.builtin.modinfo; do
        [ ! -f /in/mainline-$f ] || cp /in/mainline-$f $R/lib/modules/$krel/$f
    done
fi
mkdir -p $R/usr/libexec/unisoc-modem
cp /in/stock-upgrade-policy $R/usr/libexec/unisoc-modem/disable-stock-upgrade
chmod 0755 $R/usr/libexec/unisoc-modem/disable-stock-upgrade
ucode $R/usr/libexec/unisoc-modem/disable-stock-upgrade $R
python3 /in/stage-package-manager.py --root $R
python3 /in/euicc-source/immortalwrt/stage-lpac.py --root $R --artifacts /in/lpac
cd $R && tar -czf /out/$OUT .
ls -la /out/$OUT'
# Remove optional VPN helpers and reject accidentally inherited VPN packages.
python3 "$TOP/immortalwrt/no-vpn-payload.py" "$ROOTFS_DIR/$(basename "$OUT")"
if [ -d "$MAINLINE/modules" ]; then
    python3 "$TOP/upstream/check-container-support.py" "$MAINLINE" --rootfs "$ROOTFS_DIR/$(basename "$OUT")"
fi
rm -rf "$REGDB"
