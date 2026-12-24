#!/bin/sh
set -eu
# Build the patched fstools/block-mount APK with the ImmortalWrt 25.12.2 SDK.
sdk=immortalwrt-sdk-25.12.2-armsr-armv8_gcc-14.3.0_musl.Linux-x86_64
sdk_sha=8e2891ff99f12d1a9b7164c62064c3d47a1e766e04c3ad3f9f3d0189731f8c7d
sdk_url=https://downloads.immortalwrt.org/releases/25.12.2/targets/armsr/armv8/$sdk.tar.zst
# ImmortalWrt immortalwrt-25.12 commit that produced the 25.12.2 package feed
# build-rootfs.sh installs from (fstools/block-mount 2026.05.23~16718b6e-r1).
src_rev=718b8893212cf03a14e027f77668804df3d1949c
cd /cache
# Serialize the shared SDK when 6.x/7.x rootfs builds run in parallel.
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
export FORCE_UNSAFE_CONFIGURE=1
sed -i -E "s#(src-git --root=package base https://github\.com/immortalwrt/immortalwrt\.git)\^[0-9a-f]+#\1^$src_rev#" feeds.conf.default
grep -q "immortalwrt\.git\^$src_rev" feeds.conf.default
# A previous interrupted clone leaves a stale index; regenerate it when the
# package is not indexed yet. A pinned feed already checked out needs no network.
if [ ! -s feeds/base.index ] || ! grep -q "Source-Makefile: feeds/base/system/fstools/Makefile" feeds/base.index; then
    ./scripts/feeds update base
fi
[ "$(git -C feeds/base rev-parse HEAD)" = "$src_rev" ] || { echo 'Unexpected ImmortalWrt base feed revision' >&2; exit 1; }
./scripts/feeds install -p base fstools
P=package/feeds/base/fstools
[ -d "$P" ] || { echo 'fstools package missing from the ImmortalWrt base feed' >&2; exit 1; }
# This APK is intentionally tied to the same fstools revision as the feed.
# Fail on a changed feed instead of producing an unreviewed probe binary.
grep -q 'PKG_SOURCE_VERSION:=16718b6e3c0fc7db7be6ae5848db0eae88ac8a8b' "$P/Makefile"
sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=100/' "$P/Makefile"
mkdir -p "$P/patches"
cp /src/patches/fstools-probe-device-types.patch "$P/patches/900-mu300-probe-device-types.patch"
# Add the tested guard as a source patch too; the build applies both before CMake.
{
    printf '%s\n' '--- /dev/null' '+++ b/block-probe-guard.h'
    printf '@@ -0,0 +1,%s @@\n' "$(wc -l < /src/block-probe-guard.h)"
    sed 's/^/+/' /src/block-probe-guard.h
} > "$P/patches/901-mu300-probe-guard-header.patch"
# Fresh config: another recipe's selections (or the SDK's CONFIG_ALL default)
# must not pull in unrelated packages and kmods.
printf '%s\n' 'CONFIG_TARGET_armsr=y' 'CONFIG_TARGET_armsr_armv8=y' 'CONFIG_TARGET_armsr_armv8_DEVICE_generic=y' \
    'CONFIG_ALL=n' 'CONFIG_ALL_KMODS=n' 'CONFIG_ALL_NONSHARED=n' 'CONFIG_BUILDBOT=n' \
    'CONFIG_PACKAGE_block-mount=m' 'CONFIG_SIGNED_PACKAGES=n' > .config
sdk_make defconfig
sdk_make "$P/clean"
sdk_make -j"$JOBS" "$P/compile" V=s
apk=$(find bin -name 'block-mount-*-r100.apk' -type f)
[ -n "$apk" ] && [ "$(printf '%s\n' "$apk" | wc -l)" = 1 ] || {
    echo 'expected exactly one patched block-mount APK' >&2; exit 1;
}
cp "$apk" "/out/$OUT_NAME.part"
mv "/out/$OUT_NAME.part" "/out/$OUT_NAME"
sha256sum "/out/$OUT_NAME" | cut -d' ' -f1 > "/out/$OUT_NAME.sha256"
printf '%s\n' "$BUILD_ID" > "/out/$OUT_NAME.build-id"
