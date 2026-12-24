#!/bin/sh
# Build wpad-basic-mbedtls, hostapd-common and wifi-scripts with the Unisoc SAE
# changes using the ImmortalWrt 25.12.2 SDK.
set -eu
export FORCE_UNSAFE_CONFIGURE=1
sdk=immortalwrt-sdk-25.12.2-armsr-armv8_gcc-14.3.0_musl.Linux-x86_64
sdk_sha=8e2891ff99f12d1a9b7164c62064c3d47a1e766e04c3ad3f9f3d0189731f8c7d
sdk_url=https://downloads.immortalwrt.org/releases/25.12.2/targets/armsr/armv8/$sdk.tar.zst
# ImmortalWrt immortalwrt-25.12 commit that produced the 25.12.2 package feed
# build-rootfs.sh installs from (hostapd 2025.08.26~ca266cc2-r9, wifi-scripts 1.0-r1).
src_rev=718b8893212cf03a14e027f77668804df3d1949c
cd /cache
exec 9>/cache/build.lock
flock 9
if [ ! -d "$sdk" ]; then
    if [ ! -s sdk.tar.zst ]; then
        curl -fL --retry 3 -o sdk.tar.zst.part "$sdk_url"
        echo "$sdk_sha  sdk.tar.zst.part" | sha256sum -c -
        mv sdk.tar.zst.part sdk.tar.zst
    fi
    echo "$sdk_sha  sdk.tar.zst" | sha256sum -c -
    tar --zstd -xf sdk.tar.zst
fi
cd "$sdk"
# ImmortalWrt unexports TAR_OPTIONS and runs its host tar as root; in a restricted
# user namespace the archive ownership (e.g. uid 1000) is not mappable, so pass
# --no-same-owner explicitly on every make invocation.
sdk_make() {
    make TAR="tar --no-same-owner" "$@"
}
# The ImmortalWrt SDK's Config-build.in carries the buildbot's prompt-less
# PACKAGE_* defaults, which override .config and select every package and kmod.
# Drop those blocks so make defconfig keeps only this recipe and its deps.
python3 - "$PWD/Config-build.in" <<'STRIB'
import re, sys
path = sys.argv[1]
text = open(path).read()
text = re.sub(r'^config PACKAGE_[^\n]*\n(?:[ \t]+[^\n]*\n)*', '', text, flags=re.M)
open(path, 'w').write(text)
STRIB
sed -i -E "s#(src-git --root=package base https://github\.com/immortalwrt/immortalwrt\.git)\^[0-9a-f]+#\1^$src_rev#" feeds.conf.default
grep -q "immortalwrt\.git\^$src_rev" feeds.conf.default
# A previous interrupted clone leaves a stale index; regenerate it when the
# package is not indexed yet. A pinned feed already checked out needs no network.
if [ ! -s feeds/base.index ] || ! grep -q "Source-Makefile: feeds/base/network/services/hostapd/Makefile" feeds/base.index; then
    ./scripts/feeds update base
fi
[ "$(git -C feeds/base rev-parse HEAD)" = "$src_rev" ] || { echo 'Unexpected ImmortalWrt base feed revision' >&2; exit 1; }
./scripts/feeds install -p base hostapd wifi-scripts
H=package/feeds/base/hostapd
W=package/feeds/base/wifi-scripts
grep -q 'PKG_SOURCE_VERSION:=ca266cc24d8705eb1a2a0857ad326e48b1408b20' "$H/Makefile"
grep -q 'PKG_MIRROR_HASH:=59ac677093f524ff98588abd9f33805a336a6e929d6814222f0d784c854f2343' "$H/Makefile"
grep -qx 'PKG_VERSION:=1.0' "$W/Makefile"
# Keep APK upgrades from replacing just one half of the driver/daemon ABI.
sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=1001/' "$H/Makefile" "$W/Makefile"
python3 /src/patch-hostapd-sae.py wifi "$W/files"
python3 /src/patch-hostapd-sae.py reload "$H/files"
# Fresh config: another recipe's selections (or the SDK's CONFIG_ALL default)
# must not pull in unrelated packages and kmods.
printf '%s\n' 'CONFIG_TARGET_armsr=y' 'CONFIG_TARGET_armsr_armv8=y' 'CONFIG_TARGET_armsr_armv8_DEVICE_generic=y' \
    'CONFIG_ALL=n' 'CONFIG_ALL_KMODS=n' 'CONFIG_ALL_NONSHARED=n' 'CONFIG_BUILDBOT=n' > .config
sed -i -E '/^CONFIG_PACKAGE_(wpad[^=]*|hostapd[^=]*)=/d' .config
printf '%s\n' 'CONFIG_PACKAGE_wpad-basic-mbedtls=m' 'CONFIG_PACKAGE_hostapd-common=m' \
    'CONFIG_PACKAGE_wifi-scripts=m' 'CONFIG_WIFI_SCRIPTS_UCODE=y' \
    'CONFIG_SIGNED_PACKAGES=n' >> .config
sdk_make defconfig
# Out-of-tree Unisoc modules do not select ImmortalWrt kmod-mac80211 options.
# Preserve the official daemon's AC/AX/BE config parser and PHY support.
hostapd_make() {
    sdk_make CONFIG_DRIVER_11AC_SUPPORT=y CONFIG_DRIVER_11AX_SUPPORT=y \
        CONFIG_DRIVER_11BE_SUPPORT=y "$@"
}
hostapd_make "$H/clean"
hostapd_make "$H/prepare" V=s
source_dir=$(find build_dir/target-* -mindepth 2 -maxdepth 2 -type d -path '*/hostapd-wpad-basic-mbedtls/hostapd-*')
[ -n "$source_dir" ] && [ "$(printf '%s\n' "$source_dir" | wc -l)" = 1 ] || {
    echo 'Unisoc WPA3: expected one prepared basic-mbedtls source' >&2; exit 1;
}
python3 /src/patch-hostapd-sae.py source "$source_dir"
hostapd_make -j"$JOBS" "$H/compile" V=s
sdk_make "$W/clean"
sdk_make -j"$JOBS" "$W/compile" V=s
stage=$(mktemp -d /out/.wifi-sae.XXXXXX)
trap 'rm -rf "$stage"' EXIT
for pkg in wpad-basic-mbedtls hostapd-common wifi-scripts; do
    apk=$(find bin -type f -name "$pkg-*-r1001.apk")
    [ -n "$apk" ] && [ "$(printf '%s\n' "$apk" | wc -l)" = 1 ] || {
        echo "Unisoc WPA3: expected exactly one $pkg APK" >&2; exit 1;
    }
    cp "$apk" "$stage/"
done
(cd "$stage" && sha256sum ./*.apk > SHA256SUMS)
printf '%s\n' "$BUILD_ID" > "$stage/build-id"
printf '%s\n' 'ImmortalWrt 25.12.2 feed (immortalwrt-25.12 718b8893)' \
    'hostapd ca266cc24d8705eb1a2a0857ad326e48b1408b20' \
    'Unisoc SAE: firmware authentication + hostapd four-way handshake' > "$stage/source-info"
cp "$stage/"*.apk "$stage/SHA256SUMS" "$stage/source-info" /out/
# Publish the success marker after every APK and its checksum is in place.
mv "$stage/build-id" /out/build-id
