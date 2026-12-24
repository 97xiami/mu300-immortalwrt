#!/bin/sh
# One shared aarch64 ImmortalWrt 25.12.2 APK, built in the shared SDK cache.
set -eu
TOP=$(cd "$(dirname "$0")/.." && pwd)
ENGINE=${CONTAINER_ENGINE:-podman}
OUT=${1:?Pass the registered lpac artifact directory}
VER=${UNISOC_WRT_VER:-25.12.2}
[ "$VER" = 25.12.2 ] || { echo 'Update the pinned lpac build checks for this ImmortalWrt version' >&2; exit 1; }
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
if python3 "$TOP/immortalwrt/lpac-state.py" "$OUT" >/dev/null 2>&1; then
    echo 'eUICC lpac: verified patched APK cache'
    exit 0
fi
stamp=$(python3 -c 'import runpy,sys; print(runpy.run_path(sys.argv[1])["fingerprint"]())' "$TOP/immortalwrt/lpac-state.py")
case "$(uname -m)" in x86_64) PLAT=linux/amd64;; aarch64|arm64) PLAT=linux/arm64;; *) exit 1;; esac
cache=${MU300_SDK_CACHE:-mu300-immortalwrt-sdk-25.12.2}
$ENGINE build --platform "$PLAT" --network=host -t unisoc-hostapd-build \
    -f "$TOP/immortalwrt/hostapd.Dockerfile" "$TOP/immortalwrt"
$ENGINE run --rm --platform "$PLAT" --network=host -v "$cache:/cache" \
    -v "$TOP/immortalwrt:/src:ro" -v "$OUT:/out" -e "BUILD_ID=$stamp" \
    -e "JOBS=${UNISOC_JOBS:-4}" unisoc-hostapd-build sh /src/build-lpac-inner.sh
python3 "$TOP/immortalwrt/lpac-state.py" "$OUT" >/dev/null
