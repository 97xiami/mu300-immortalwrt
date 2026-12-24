#!/bin/sh
set -eu
TOP=$(cd "$(dirname "$0")/.." && pwd)
ENGINE=${CONTAINER_ENGINE:-podman}
OUT=${1:-$TOP/work/iwinfo-ap-scan}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
BUILD_ID=$(python3 -c 'import runpy,sys; print(runpy.run_path(sys.argv[1])["build_id"]())' "$TOP/immortalwrt/iwinfo-ap-scan-state.py")
if [ -s "$OUT/build-id" ] && python3 "$TOP/immortalwrt/iwinfo-ap-scan-state.py" "$OUT" >/dev/null; then
    echo 'SC2355 AP scan: verified library APK cache'
    exit 0
fi
# Reuse the shared ImmortalWrt SDK cache and cross toolchain.
case "$(uname -m)" in x86_64) PLAT=linux/amd64;; aarch64|arm64) PLAT=linux/arm64;; *) exit 1;; esac
cache=${MU300_SDK_CACHE:-mu300-immortalwrt-sdk-25.12.2}
$ENGINE build --platform "$PLAT" --network=host -t unisoc-hostapd-build \
    -f "$TOP/immortalwrt/hostapd.Dockerfile" "$TOP/immortalwrt"
$ENGINE run --rm --platform "$PLAT" --network=host -v "$cache:/cache" \
    -v "$TOP/immortalwrt:/src:ro" -v "$OUT:/out" \
    -e "BUILD_ID=$BUILD_ID" -e "JOBS=${UNISOC_JOBS:-4}" \
    --entrypoint /bin/sh unisoc-hostapd-build /src/build-iwinfo-ap-scan-inner.sh
python3 "$TOP/immortalwrt/iwinfo-ap-scan-state.py" "$OUT" >/dev/null
