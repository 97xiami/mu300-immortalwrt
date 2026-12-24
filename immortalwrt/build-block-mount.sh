#!/bin/sh
# Build a patched ImmortalWrt 25.12.2 block-mount APK, not an LD_PRELOAD
# workaround or UI-only filter. The SDK cache is separate from the kernel build;
# no kernel rebuild is needed.
set -eu
TOP=$(cd "$(dirname "$0")/.." && pwd)
ENGINE=${CONTAINER_ENGINE:-podman}
OUT=${1:-$TOP/work/block-mount-mu300.apk}
mkdir -p "$(dirname "$OUT")"
OUT=$(cd "$(dirname "$OUT")" && pwd)/$(basename "$OUT")
stamp=$(cat "$TOP/immortalwrt/block-mount.Dockerfile" "$TOP/immortalwrt/build-block-mount.sh" \
    "$TOP/immortalwrt/build-block-mount-inner.sh" "$TOP/immortalwrt/block-probe-guard.h" \
    "$TOP/immortalwrt/patches/fstools-probe-device-types.patch" | sha256sum | cut -d' ' -f1)
if [ -s "$OUT" ] && [ -s "$OUT.build-id" ] && [ -s "$OUT.sha256" ] &&
   [ "$(cat "$OUT.build-id")" = "$stamp" ] &&
   [ "$(sha256sum "$OUT" | cut -d' ' -f1)" = "$(cat "$OUT.sha256")" ]; then
    echo "block-mount: verified patched APK cache"
    exit 0
fi
$ENGINE build --platform linux/amd64 --network=host -t mu300-block-sdk-build \
    -f "$TOP/immortalwrt/block-mount.Dockerfile" "$TOP/immortalwrt"
# A named volume keeps the SDK off slow Windows bind mounts. An explicit cache
# directory can also be supplied by Linux/WSL developers (MU300_SDK_CACHE).
cache=${MU300_SDK_CACHE:-${MU300_BLOCK_SDK_CACHE:-mu300-immortalwrt-sdk-25.12.2}}
$ENGINE run --rm --platform linux/amd64 --network=host -v "$cache:/cache" \
    -v "$TOP/immortalwrt:/src:ro" \
    -v "$(dirname "$OUT"):/out" -e "OUT_NAME=$(basename "$OUT")" -e "BUILD_ID=$stamp" \
    -e "JOBS=${UNISOC_JOBS:-4}" mu300-block-sdk-build sh /src/build-block-mount-inner.sh
