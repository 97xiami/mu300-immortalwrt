#!/usr/bin/env python3
"""Assemble the desktop installer payload of a plain MU300 ImmortalWrt firmware directory.

The firmware directory is what the installer opens: the payload files
(boot-linux.img, mu300-immortalwrt.tar.gz, busybox, rootfs-critical.sha256,
rootfs.requirements) at its root, the Python installer and its boot assets in
desktop/, the Windows/Linux GUI builds under tools/ and ImmortalWrt-Installer*,
and desktop/manifest.json format 3 with payload and desktop checksums.
No module or archive packaging format is produced.
"""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import runpy
import shutil

TOP = Path(__file__).resolve().parents[1]
PAYLOAD = ('boot-linux.img', 'mu300-immortalwrt.tar.gz', 'busybox',
           'rootfs-critical.sha256', 'rootfs.requirements')
# Launchers pass the same CLI flags as the installer; the GUI backend and the
# Python fallback share the package root.
ACTIONS = {'start-installer': '', 'install-to-internal-storage': '--part',
           'install-to-userdata-image': '--data', 'reinstall-internal-system': '--reinstall-part',
           'resume-internal-install': '--resume', 'switch-to-immortalwrt': '--boot-immortalwrt',
           'update-immortalwrt': '--update'}
# The portable GUI builds produced by installer/build.py on Windows and Linux.
GUI_PLATFORMS = (('windows-x64', 'IMMORTALWRT_GUI_ARTIFACT', 'windows', 'GUI-BUILD.json'),
                 ('linux-x64', 'IMMORTALWRT_GUI_LINUX_ARTIFACT', 'linux-x64', 'GUI-BUILD-linux.json'))


def sha(path):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        for block in iter(lambda: f.read(1048576), b''): h.update(block)
    return h.hexdigest()


def attach_gui(stage):
    """Copy the fingerprinted GUI builds into the firmware directory.

    IMMORTALWRT_GUI_PLATFORMS selects the platforms (for example `linux-x64`);
    the default is both Windows and Linux. A release carries both.
    """
    package_gui = runpy.run_path(str(TOP/'installer/package_gui.py'))
    sources = package_gui['sources']()
    docs = stage/'docs'; docs.mkdir(exist_ok=True)
    selected = [p.strip() for p in os.environ.get(
        'IMMORTALWRT_GUI_PLATFORMS', ','.join(p[0] for p in GUI_PLATFORMS)).split(',') if p.strip()]
    unknown = sorted(set(selected) - {p[0] for p in GUI_PLATFORMS})
    if unknown:
        raise ValueError('Unknown GUI platform: '+', '.join(unknown))
    for platform, variable, directory, record in GUI_PLATFORMS:
        if platform not in selected: continue
        artifact = Path(os.environ.get(variable, str(TOP/'installer/artifacts'/directory)))
        metadata = artifact/'build.json'
        if not metadata.is_file():
            raise ValueError(f'Portable GUI build missing: {metadata} (run python installer/build.py or set {variable})')
        build = json.loads(metadata.read_text(encoding='utf-8'))
        if build.get('protocol') != 1 or build.get('platform') != platform:
            raise ValueError('Portable GUI platform/protocol mismatch: expected '+platform)
        if build.get('source') != sources:
            raise ValueError('Portable GUI build is stale: '+platform+'; rebuild installer/build.py')
        for name, wanted in build.get('files', {}).items():
            source = (artifact/name).resolve()
            if ('\\' in name or not source.is_relative_to(artifact.resolve()) or not source.is_file()
                    or sha(source) != wanted):
                raise ValueError('Portable GUI checksum/path mismatch: '+platform+': '+name)
        actual = {p.relative_to(artifact).as_posix() for p in artifact.rglob('*') if p.is_file() and p != metadata}
        if actual != set(build.get('files', {})):
            raise ValueError('Portable GUI build contains unrecorded files: '+platform)
        for name in build['files']:
            target = stage/name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(artifact/name, target)
        shutil.copy2(metadata, docs/record)
    shutil.copy2(TOP/'installer/GUIDE.md', stage/'START-HERE.md')
    for source, name in (('PROTOCOL.md', 'INSTALLER-PROTOCOL.md'), ('README.md', 'GUI-BUILD.md'),
                         ('VERIFICATION.md', 'GUI-VERIFICATION.md')):
        shutil.copy2(TOP/'installer'/source, docs/name)
    if (TOP/'installer/screenshots').is_dir():
        shutil.copytree(TOP/'installer/screenshots', docs/'screenshots', dirs_exist_ok=True)


def assemble(stage, repair, kernel, kernel_release=None, release_json=None):
    stage = Path(stage)
    if (stage/'desktop').exists(): raise ValueError('desktop already exists; use a clean firmware staging directory')
    for name in PAYLOAD:
        if not (stage/name).is_file(): raise ValueError('missing firmware payload: '+name)
    dest = stage/'desktop'; assets = dest/'files/boot'; assets.mkdir(parents=True)
    for n in ('installer.py', 'binary_io.py', 'boot_control.py', 'update_control.py', 'boot_image.py',
              'android-image.sh', 'android-write-part.sh', 'android-write-free.sh', 'android-loop.sh',
              'local-update.sh', 'PORT-SOURCES.json'):
        shared = {'binary_io.py': 'binary_io.py', 'boot_control.py': 'boot_image.py', 'update_control.py': 'mu300_update.py'}
        shutil.copyfile(TOP/'installer/backend'/shared[n] if n in shared else TOP/'desktop'/n, dest/n)
    shutil.copyfile(TOP/'tools/android-bootchain.sh', dest/'android-bootchain.sh')
    shutil.copyfile(TOP/'tools/mu300-vendor-from-device.sh', stage/'mu300-vendor-from-device.sh')
    shutil.copyfile(TOP/'installer/backend/windows_mtp.py', dest/'windows_mtp.py')
    shutil.copyfile(TOP/'installer/backend/storage.py', dest/'storage.py')
    shutil.copyfile(TOP/'installer/backend/gpt.py', dest/'gpt.py')
    shutil.copyfile(TOP/'rootfs/overlay/opt/mu300/lib/storage.sh', dest/'storage-lib.sh')
    shutil.copyfile(TOP/'rootfs/overlay/opt/mu300/lib/storage.sh', assets/'storage-lib.sh')
    for p in (TOP/'desktop/boot').iterdir():
        if p.is_file(): shutil.copyfile(p, assets/p.name)
    shutil.copyfile(TOP/'boot/init', assets/'original-init')
    shutil.copyfile(TOP/'boot/internal-ext4.sh', assets/'internal-ext4.sh')
    shutil.copyfile(TOP/'boot/build-boot-image.py', assets/'build-boot-image.py')
    shutil.copyfile(TOP/'rootfs/overlay/opt/mu300/bin/mu300-update', dest/'mu300-update-library.sh')
    spec = importlib.util.spec_from_file_location('repair_prepare', TOP/'desktop/prepare-tools.py')
    mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
    (assets/'repair').mkdir(); mod.prepare(Path(repair), assets/'repair')
    (stage/'docs').mkdir()
    shutil.copyfile(TOP/'desktop/README.md', stage/'docs/DESKTOP-INSTALL.md')
    shutil.copyfile(TOP/'desktop/installer.py', stage/'ImmortalWrt-Installer.py')
    launchers = stage/'launchers'; launchers.mkdir()
    for name, flags in ACTIONS.items():
        cmd = ('@echo off\r\ncd /d "%~dp0.."\r\nif exist "tools\\backend\\immortalwrt-backend.exe" (\r\n'
               '  "tools\\backend\\immortalwrt-backend.exe" --cli --package-root "%cd%" ' + flags + ' --no-pause %*\r\n'
               ') else (\r\n  py -3 "ImmortalWrt-Installer.py" ' + flags + ' --no-pause %*\r\n)\r\npause\r\n')
        (launchers/(name+'.cmd')).write_bytes(cmd.encode())
        (launchers/(name+'.sh')).write_text('#!/bin/sh\ncd "$(dirname "$0")/.." || exit 1\n'
            'if [ -x ./tools/linux/backend/immortalwrt-backend ]; then\n'
            '  exec ./tools/linux/backend/immortalwrt-backend --cli --package-root "$PWD" '+flags+' "$@"\n'
            'fi\nexec python3 ImmortalWrt-Installer.py '+flags+' "$@"\n', newline='\n')
        (launchers/(name+'.sh')).chmod(0o755)
    if release_json:
        shutil.copyfile(Path(release_json), dest/'release.json')
    # The Windows/Linux GUI builds are required for a release firmware directory.
    # IMMORTALWRT_GUI_OPTIONAL=1 skips them for local rootfs/kernel checks.
    if os.environ.get('IMMORTALWRT_GUI_OPTIONAL') != '1':
        attach_gui(stage)
    # This guide is packaged per firmware; keep the shared GUI sources unchanged.
    guide = stage/'START-HERE.md'
    if guide.is_file():
        login = ('**MU300 / F50 / V50 / U30Air initial login:** username `root`, password `root`. '
                 'Updates that preserve settings retain your existing password.\n\n'
                 '**MU300 / F50 / V50 / U30Air 首次登录：**用户名 `root`，默认密码 `root`。'
                 '保留配置更新继续使用原密码。\n\n')
        guide.write_text(login + guide.read_text(encoding='utf-8'), encoding='utf-8', newline='\n')
    payload = {name: sha(stage/name) for name in PAYLOAD}
    desktop = {p.relative_to(stage).as_posix(): sha(p) for p in sorted(stage.rglob('*'))
               if p.is_file() and p.relative_to(stage).as_posix() != 'desktop/manifest.json'
               and p.relative_to(stage).as_posix() not in payload}
    manifest = {'format': 3, 'kernel': kernel, 'kernel_release': kernel_release or kernel,
                'payload': payload, 'desktop': desktop,
                'source': {n: sha(TOP/'desktop'/n) for n in ('installer.py', 'boot_image.py')}}
    (dest/'manifest.json').write_text(json.dumps(manifest, indent=2)+'\n')
    return manifest


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--stage', type=Path, required=True); p.add_argument('--tools', type=Path, required=True)
    p.add_argument('--kernel', choices=('6.18',), required=True)
    p.add_argument('--kernel-release'); p.add_argument('--release-json', type=Path)
    a = p.parse_args(); assemble(a.stage, a.tools, a.kernel, a.kernel_release, a.release_json)
