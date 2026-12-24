#!/bin/sh
# Build once for all armsr rootfs users; reuse the existing ImmortalWrt SDK.
set -eu
TOP=$(cd "$(dirname "$0")/.." && pwd)
ENGINE=${CONTAINER_ENGINE:-podman}
VER=${UNISOC_WRT_VER:-25.12.2}
[ "$VER" = 25.12.2 ] || { echo 'Review uhttpd recipe for the selected ImmortalWrt release' >&2; exit 1; }
OUT=${1:-${UNISOC_UHTTPD_APKS:-$(python3 "$TOP/immortalwrt/uhttpd-state.py" --path)}}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
if python3 "$TOP/immortalwrt/uhttpd-state.py" "$OUT" >/dev/null 2>&1; then
    echo 'uhttpd: verified patched APK cache'
    exit 0
fi
stamp=$(python3 "$TOP/immortalwrt/uhttpd-state.py" --fingerprint)
case "$(uname -m)" in x86_64) PLAT=linux/amd64;; aarch64|arm64) PLAT=linux/arm64;; *) exit 1;; esac
cache=${MU300_SDK_CACHE:-mu300-immortalwrt-sdk-25.12.2}
$ENGINE build --platform "$PLAT" --network=host -t unisoc-hostapd-build \
    -f "$TOP/immortalwrt/hostapd.Dockerfile" "$TOP/immortalwrt"
$ENGINE run --rm --platform "$PLAT" --network=host -v "$cache:/cache" \
    -v "$TOP/immortalwrt:/src:ro" -v "$OUT:/out" -e "BUILD_ID=$stamp" \
    -e "JOBS=${UNISOC_JOBS:-4}" unisoc-hostapd-build sh /src/build-uhttpd-inner.sh
python3 "$TOP/immortalwrt/uhttpd-state.py" "$OUT"
