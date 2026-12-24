#!/bin/sh
# Build the patched uhttpd APK set with the ImmortalWrt 25.12.2 SDK.
set -eu
export FORCE_UNSAFE_CONFIGURE=1
sdk=immortalwrt-sdk-25.12.2-armsr-armv8_gcc-14.3.0_musl.Linux-x86_64
sdk_sha=8e2891ff99f12d1a9b7164c62064c3d47a1e766e04c3ad3f9f3d0189731f8c7d
sdk_url=https://downloads.immortalwrt.org/releases/25.12.2/targets/armsr/armv8/$sdk.tar.zst
# ImmortalWrt immortalwrt-25.12 commit that produced the 25.12.2 package feed
# build-rootfs.sh installs from (uhttpd 2026-11-05~93b05e0b-r1).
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
if [ ! -s feeds/base.index ] || ! grep -q "Source-Makefile: feeds/base/network/services/uhttpd/Makefile" feeds/base.index; then
    ./scripts/feeds update base
fi
[ "$(git -C feeds/base rev-parse HEAD)" = "$src_rev" ] || { echo 'Unexpected ImmortalWrt base feed revision' >&2; exit 1; }
./scripts/feeds install -p base uhttpd
P=package/feeds/base/uhttpd
[ -d "$P" ] || { echo 'uhttpd package missing from the ImmortalWrt base feed' >&2; exit 1; }
cp /src/uhttpd/Makefile "$P/Makefile"
mkdir -p "$P/patches"
cp /src/uhttpd/*.patch "$P/patches/"
# Fresh config: another recipe's selections (or the SDK's CONFIG_ALL default)
# must not pull in unrelated packages and kmods.
printf '%s\n' 'CONFIG_TARGET_armsr=y' 'CONFIG_TARGET_armsr_armv8=y' 'CONFIG_TARGET_armsr_armv8_DEVICE_generic=y' \
    'CONFIG_ALL=n' 'CONFIG_ALL_KMODS=n' 'CONFIG_ALL_NONSHARED=n' 'CONFIG_BUILDBOT=n' > .config
sed -i -E '/^CONFIG_PACKAGE_uhttpd[^=]*=/d' .config
printf '%s\n' 'CONFIG_PACKAGE_uhttpd=m' 'CONFIG_PACKAGE_uhttpd-mod-ubus=m' \
    'CONFIG_PACKAGE_uhttpd-mod-ucode=m' 'CONFIG_PACKAGE_uhttpd-mod-lua=m' 'CONFIG_SIGNED_PACKAGES=n' >> .config
sdk_make defconfig
grep -qx 'CONFIG_TARGET_armsr_armv8=y' .config
sdk_make "$P/clean"
sdk_make -j"$JOBS" "$P/compile" V=s
stage=$(mktemp -d /out/.uhttpd.XXXXXX)
trap 'rm -rf "$stage"' EXIT
version='2026.11.05~93b05e0b-r1001'
for pkg in uhttpd uhttpd-mod-ubus uhttpd-mod-ucode uhttpd-mod-lua; do
    apk=$(find bin -type f -name "$pkg-$version.apk")
    [ -n "$apk" ] && [ "$(printf '%s\n' "$apk" | wc -l)" = 1 ] || { echo "Missing/ambiguous $pkg APK" >&2; exit 1; }
    cp "$apk" "$stage/"
done
(cd "$stage" && "/cache/$sdk/staging_dir/host/bin/apk" mkndx --allow-untrusted --output packages.adb ./*.apk && sha256sum ./*.apk packages.adb > SHA256SUMS)
printf '%s\n' "$version" > "$stage/version"
printf '%s\n' "$BUILD_ID" > "$stage/build-id"
printf '%s\n' 'uhttpd 93b05e0b65d91c23c5aa8fdde378df1f174ec71d' \
    'PR #50: 2060df7cc6561320985f6f1cf9a84c4907d02da8' \
    'listen: count an already blocked listener only once' > "$stage/source-info"
cp "$stage/"*.apk "$stage/packages.adb" "$stage/SHA256SUMS" "$stage/version" "$stage/source-info" /out/
mv "$stage/build-id" /out/build-id
