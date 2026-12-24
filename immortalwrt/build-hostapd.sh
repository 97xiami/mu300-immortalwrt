#!/bin/sh
# Build all three matching APKs: wpad-basic-mbedtls, hostapd-common and wifi-scripts.
set -eu
TOP=$(cd "$(dirname "$0")/.." && pwd)
ENGINE=${CONTAINER_ENGINE:-podman}
VER=${UNISOC_WRT_VER:-25.12.2}
[ "$VER" = 25.12.2 ] || {
    echo 'Unisoc WPA3: update the pinned source/build checks for this ImmortalWrt version' >&2
    exit 1
}
OUT=${1:-$TOP/work/wifi-sae}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
stamp=$(cat "$TOP/immortalwrt/build-hostapd.sh" "$TOP/immortalwrt/build-hostapd-inner.sh" \
    "$TOP/immortalwrt/hostapd.Dockerfile" "$TOP/immortalwrt/patch-hostapd-sae.py" \
    "$TOP/immortalwrt/hostapd-unisoc-sae.h" "$TOP/immortalwrt/hostapd-unisoc.sh" \
    "$TOP/immortalwrt/hostapd-unisoc.uc" "$TOP/immortalwrt/wifi-sae-state.py" |
    sha256sum | cut -d' ' -f1)
if [ -s "$OUT/build-id" ] && [ "$(cat "$OUT/build-id")" = "$stamp" ] &&
    [ -s "$OUT/SHA256SUMS" ] && python3 "$TOP/immortalwrt/wifi-sae-state.py" "$OUT" >/dev/null; then
    echo 'Unisoc WPA3: verified APK cache'
    exit 0
fi
# Share the buildroot's host architecture with ModemManager and BlueZ.
case "$(uname -m)" in x86_64) PLAT=linux/amd64;; aarch64|arm64) PLAT=linux/arm64;; *) echo 'Unsupported build host architecture' >&2; exit 1;; esac
cache=${MU300_SDK_CACHE:-mu300-immortalwrt-sdk-25.12.2}
$ENGINE build --platform "$PLAT" --network=host -t unisoc-hostapd-build \
    -f "$TOP/immortalwrt/hostapd.Dockerfile" "$TOP/immortalwrt"
$ENGINE run --rm --platform "$PLAT" --network=host \
    -v "$cache:/cache" \
    -v "$TOP/immortalwrt:/src:ro" -v "$OUT:/out" \
    -e "BUILD_ID=$stamp" -e "JOBS=${UNISOC_JOBS:-4}" \
    unisoc-hostapd-build sh /src/build-hostapd-inner.sh
python3 "$TOP/immortalwrt/wifi-sae-state.py" "$OUT" >/dev/null
