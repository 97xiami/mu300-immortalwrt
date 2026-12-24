#!/bin/sh
# Build the patched lpac 2.3.0 APK with the ImmortalWrt 25.12.2 SDK.
set -eu
export FORCE_UNSAFE_CONFIGURE=1
sdk=immortalwrt-sdk-25.12.2-armsr-armv8_gcc-14.3.0_musl.Linux-x86_64
sdk_sha=8e2891ff99f12d1a9b7164c62064c3d47a1e766e04c3ad3f9f3d0189731f8c7d
sdk_url=https://downloads.immortalwrt.org/releases/25.12.2/targets/armsr/armv8/$sdk.tar.zst
# ImmortalWrt 25.12.2 package feed revision (feeds.buildinfo).
packages_rev=84bd86384928955b568988ca0e09e2c78c75173d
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
grep -q "immortalwrt/packages\.git\^$packages_rev" feeds.conf.default
# A previous interrupted clone leaves a stale index; regenerate it when lpac
# is not indexed yet. A pinned feed already checked out needs no network.
if [ ! -s feeds/packages.index ] || ! grep -q "Source-Makefile: feeds/packages/utils/lpac/Makefile" feeds/packages.index; then
    ./scripts/feeds update packages
fi
[ "$(git -C feeds/packages rev-parse HEAD)" = "$packages_rev" ] || { echo 'Unexpected ImmortalWrt packages feed revision' >&2; exit 1; }
[ -f feeds/packages/utils/lpac/Makefile ] || { echo 'lpac package missing from the ImmortalWrt packages feed' >&2; exit 1; }
grep -qx 'PKG_VERSION:=2.3.0' feeds/packages/utils/lpac/Makefile
grep -qx 'PKG_HASH:=661dffbd1e9e5732dab4a0bb0a9837d4906c8c66bd748bda262fe3e8d3e420f6' feeds/packages/utils/lpac/Makefile
./scripts/feeds install -p packages lpac
P=package/feeds/packages/lpac
[ -d "$P" ] || { echo 'lpac package was not installed from the feed' >&2; exit 1; }
sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=1001/' feeds/packages/utils/lpac/Makefile
# The build may prepare the source again during compile. Apply through its
# package patch stack, so every prepare gets the reviewed transport fixes.
mkdir -p feeds/packages/utils/lpac/patches
cp /src/lpac-stdio.patch feeds/packages/utils/lpac/patches/900-unisoc-stdio.patch
# Fresh config: another recipe's selections (or the SDK's CONFIG_ALL default)
# must not pull in unrelated packages and kmods.
printf '%s\n' 'CONFIG_TARGET_armsr=y' 'CONFIG_TARGET_armsr_armv8=y' 'CONFIG_TARGET_armsr_armv8_DEVICE_generic=y' \
    'CONFIG_ALL=n' 'CONFIG_ALL_KMODS=n' 'CONFIG_ALL_NONSHARED=n' 'CONFIG_BUILDBOT=n' > .config
sed -i -E '/^CONFIG_PACKAGE_lpac=|^CONFIG_LPAC_WITH_|^# CONFIG_LPAC_WITH_/d' .config
printf '%s\n' 'CONFIG_PACKAGE_lpac=m' '# CONFIG_LPAC_WITH_PCSC is not set' \
    '# CONFIG_LPAC_WITH_AT is not set' '# CONFIG_LPAC_WITH_UQMI is not set' \
    '# CONFIG_LPAC_WITH_MBIM is not set' 'CONFIG_SIGNED_PACKAGES=n' >> .config
sdk_make defconfig
grep -qx 'CONFIG_TARGET_armsr_armv8=y' .config || { echo 'SDK is not armsr/armv8' >&2; exit 1; }
sdk_make "$P/clean"
sdk_make "$P/prepare" V=s
source_dir=$(find build_dir/target-* -mindepth 1 -maxdepth 2 -type d -name lpac-2.3.0)
[ -n "$source_dir" ] && [ "$(printf '%s\n' "$source_dir" | wc -l)" = 1 ] || { echo 'Expected one prepared lpac source' >&2; exit 1; }
python3 /src/patch-lpac.py --verify "$source_dir"
sdk_make -j"$JOBS" "$P/compile" V=s
# The APK is built from the verified prepared source; ImmortalWrt cleans the
# source tree after compile, so only the source check before compile applies.
apk=$(find bin -type f -name 'lpac-2.3.0-r1001.apk')
[ -n "$apk" ] && [ "$(printf '%s\n' "$apk" | wc -l)" = 1 ] || { echo 'Expected one patched lpac APK' >&2; exit 1; }
stage=$(mktemp -d /out/.lpac.XXXXXX)
trap 'rm -rf "$stage"' EXIT
cp "$apk" "$stage/"
(cd "$stage" && sha256sum ./*.apk > SHA256SUMS)
printf '%s\n' "$BUILD_ID" > "$stage/build-id"
printf '%s\n' 'ImmortalWrt 25.12.2 feed / lpac 2.3.0-r1001' \
    'upstream 2.3.0 archive: 661dffbd1e9e5732dab4a0bb0a9837d4906c8c66bd748bda262fe3e8d3e420f6' \
    'stdio connect/open/transmit success tests and NULL error cleanup corrected' > "$stage/source-info"
cp "$stage/"*.apk "$stage/SHA256SUMS" "$stage/source-info" /out/
mv "$stage/build-id" /out/build-id
