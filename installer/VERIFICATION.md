# Installer verification — MU300 (F50 / V50 / U30 Air) + ImmortalWrt trim (2026-12-24)

Scope verified: this checkout is a host installer for ZTE F50 / V50 / U30 Air (MU300 family) on Windows x64 and Linux x86_64 with ImmortalWrt only. E5, U30 Pro / F50 Pro and their native boot containers, macOS, Android control-app, OTA/diff, release-index, Magisk/TF/ZIP packaging and attach were removed.

## Executed

- `python3 -m compileall` over the trimmed installer tree: passed.
- Upstream test suite copied to a scratch harness under `.work/` and adapted for the plain-directory (format 3) manifest, MU300-only fixtures, `DISTRIB_ID='ImmortalWrt'` and the F50 / V50 / U30 Air-only device scope:
  - `332 tests` passed, `9 skipped` (skips require unavailable optional host tools or the ARM64 Docker/C toolchain, e.g. ext4 tools/root shell checks and the ARM64 unit binary).
  - Covered: package inspection (`test_package_paths`), install evidence/uninstall evidence (`test_uninstall_evidence`, `test_uninstall_journal`, `test_mu300_region`), uninstall flows (`test_uninstall`, `test_uninstall_bcb`, `test_uninstall_entry`, `test_uninstall_growth`, `test_uninstall_android_growth`, `test_android_growth_boot`), boot recovery/switch (`test_boot_recovery`, `test_boot_switch`, `test_mu300_boot_switch`), supported model profiles incl. M3/U30 Air (`test_m3_model`), update/SSH (`test_mu300_update`, `test_ssh_runtime`, `test_immortalwrt_confirmation`, `test_preflight_reconnect`, `test_flow_boundaries`), capacity/online shrink/expand (`test_capacity_recovery`, `test_online_shrink`, `test_expand_space`, `test_f2fs_superblock_native`), compatibility CLI (`test_legacy_cli`), binary transport (`test_binary_io`), state/recovery/backup, USB/wireless ADB, diagnostics and helpers.
  - `test_distribution_paths`: native Rust package resolver tests compiled with `rustc --edition=2021 --test` and passed (1/1).
- UI: `npx tsc -b` passed; `npm test` (vitest) `18 passed`; `npm run build` (Vite production bundle) passed.
- Rust host: `cargo check` in `ui/src-tauri` passed on Linux (Tauri 2 / WebKitGTK available); `distribution.rs` compiled standalone with `rustc --edition=2021 --test` and its tests passed.
- Linux host build inputs: `build.native_platform()` accepts `linux/x86_64 -> linux-x64` and `win32/amd64 -> windows-x64`, rejects macOS/ARM; `platform-tools-linux.json` is pinned to Google `platform-tools_r37.0.1-linux.zip` and its verified SHA-256; `package_gui.sources()` resolves 78 current source inputs with no removed OTA/macOS/mobile/Pro paths.
- `device/f2fs-online-arm64` was rebuilt from the renamed `device/f2fs-online.c` (aarch64 static ELF, zig cross-compiler in this environment), `device/build.json` hashes were updated, `backend.online_shrink.helper_files()` validates the pair, and the host C regression test passed. The ARM64 Docker unit binary was skipped because that optional toolchain is unavailable.
- Scratch install of `lz4`/`paramiko` was only for running tests offline; production requirements remain in `requirements-build.txt`.

## Not applicable after scope removal

These upstream suites test removed features and were not run: E5 profiles/adapters and E5 firmware integration (`test_e5_boot_state`, `test_k1_profile`, `test_lym10k_profile`, `test_changxing60_profile`, `test_method_routing`, `test_model_compat`, `test_family_integration`); U30 Pro / F50 Pro native products and boot containers (`test_native_products`, `test_u30pro_boot`, `test_native_worker`, the Pro cases in `test_android_growth_boot`); Android host/controller (`test_android_host`, `test_mobile_*`, `test_package_android`, `test_android_release_refresh`, `test_audit_regressions`, `test_connection_reliability`); Apple Silicon macOS and package attach (`test_macos_integration`, attach parts of `test_package_paths`, release-index/archive tests); OTA/Diff Studio (`test_ota*`, `test_diff_packaging`, `test_dnsmasq_apk_transaction`, `test_release_*`); Magisk hotfix/build resume (`test_hotfix`, `test_build_resume`, `test_archive_tools`).

## Not performed / limitations

- No full Tauri release binary (`tauri build`), Playwright/WebView smoke, hardware ADB/SSH connection, device partition write or firmware flash was performed here.
- ImmortalWrt acceptance is enforced by code and synthetic metadata tests (`DISTRIB_ID='ImmortalWrt'`, `.mu300/boot-os=immortalwrt`, `immortalwrt/etc/...`); real firmware/device acceptance remains to be verified by the firmware build and hardware run.
- U30 Pro / F50 Pro device profiles and native boot containers were removed end-to-end; only `f50`, `v50` and `u30air` profiles remain.
- Linux artifact attachment is performed by the firmware packaging scripts (outside this checkout), which validate `build.json` and copy the Windows/Linux artifact directories described in `README.md`.
