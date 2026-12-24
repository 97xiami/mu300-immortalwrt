#!/bin/sh
# Build the SC2355 AP scan library APK with the ImmortalWrt 25.12.2 SDK.
set -eu
export FORCE_UNSAFE_CONFIGURE=1
sdk=immortalwrt-sdk-25.12.2-armsr-armv8_gcc-14.3.0_musl.Linux-x86_64
sdk_sha=8e2891ff99f12d1a9b7164c62064c3d47a1e766e04c3ad3f9f3d0189731f8c7d
sdk_url=https://downloads.immortalwrt.org/releases/25.12.2/targets/armsr/armv8/$sdk.tar.zst
# ImmortalWrt immortalwrt-25.12 commit that produced the 25.12.2 package feed
# build-rootfs.sh installs from (libiwinfo 2026.11.28~c67b30a5-r1).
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
if [ ! -s feeds/base.index ] || ! grep -q "Source-Makefile: feeds/base/network/utils/iwinfo/Makefile" feeds/base.index; then
    ./scripts/feeds update base
fi
[ "$(git -C feeds/base rev-parse HEAD)" = "$src_rev" ] || { echo 'Unexpected ImmortalWrt base feed revision' >&2; exit 1; }
./scripts/feeds install -p base libiwinfo
P=package/feeds/base/iwinfo
[ -d "$P" ] || { echo 'iwinfo package missing from the ImmortalWrt base feed' >&2; exit 1; }
grep -q 'PKG_SOURCE_VERSION:=c67b30a5bcc2c57ba2d7c6ade3b45f63a562fe10' "$P/Makefile"
grep -q 'PKG_MIRROR_HASH:=4b14c2df1e273acf187558ac847a7327da7a1be895b685c04adb9dcaf44ae7cf' "$P/Makefile"
sed -i 's/^PKG_RELEASE:=.*/PKG_RELEASE:=1001/' "$P/Makefile"
# Fresh config: another recipe's selections (or the SDK's CONFIG_ALL default)
# must not pull in unrelated packages and kmods.
printf '%s\n' 'CONFIG_TARGET_armsr=y' 'CONFIG_TARGET_armsr_armv8=y' 'CONFIG_TARGET_armsr_armv8_DEVICE_generic=y' \
    'CONFIG_ALL=n' 'CONFIG_ALL_KMODS=n' 'CONFIG_ALL_NONSHARED=n' 'CONFIG_BUILDBOT=n' > .config
grep -q '^CONFIG_PACKAGE_libiwinfo=m$' .config || printf '\nCONFIG_PACKAGE_libiwinfo=m\nCONFIG_SIGNED_PACKAGES=n\n' >> .config
sdk_make defconfig
sdk_make "$P/clean"
sdk_make "$P/prepare" V=s
source_dir=$(find build_dir/target-* -mindepth 1 -maxdepth 1 -type d -name 'libiwinfo-2026.11.28~c67b30a5')
[ -n "$source_dir" ] && [ "$(printf '%s\n' "$source_dir" | wc -l)" = 1 ] || { echo 'Expected one prepared libiwinfo source' >&2; exit 1; }
python3 /src/patch-iwinfo-ap-scan.py "$source_dir"
# A new backend revision edits the prepared C file. Invalidate the package's
# build dependency through its own prepare stamp, retaining source/tool caches.
for stamp in "$source_dir"/.prepared_*; do
    [ -f "$stamp" ] && touch "$stamp"
done
sdk_make -j"$JOBS" "$P/compile" V=s
apk=$(find bin -type f -name 'libiwinfo20230701-2026.11.28~c67b30a5-r1001.apk')
[ -n "$apk" ] && [ "$(printf '%s\n' "$apk" | wc -l)" = 1 ] || { echo 'Expected one patched libiwinfo APK' >&2; exit 1; }
cp "$apk" /out/
(cd /out && sha256sum libiwinfo20230701-2026.11.28~c67b30a5-r1001.apk > SHA256SUMS)
printf '%s\n' "$BUILD_ID" > /out/build-id
