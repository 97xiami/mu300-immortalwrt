#!/usr/bin/env python3
"""Validate a built ImmortalWrt rootfs tarball and write the install/update requirement files.

The firmware directory carries the rootfs as mu300-immortalwrt.tar.gz.  The
installer and the on-device updater use rootfs-critical.sha256 (readback check
after writing a root) and rootfs.requirements (free space and inode budget for
a preserving update).  Nothing here writes a packaging format: no payload
checksum list and no module staging.
"""
import hashlib
import posixpath
import sys
import tarfile
from pathlib import Path


def manifest(stage):
    stage = Path(stage)
    members = {}
    kib = 0
    with tarfile.open(stage / 'mu300-immortalwrt.tar.gz', 'r:gz') as archive:
        for m in archive:
            name = posixpath.normpath(m.name)
            if name.startswith('/') or name == '..' or name.startswith('../'):
                raise ValueError(f'unsafe archive path: {m.name}')
            # Do not extract through a parent symlink, whatever archive order.
            members[name] = m
            kib += ((m.size + 4095) // 4096) * 4 if m.isfile() else 4
        for name in members:
            parent = posixpath.dirname(name)
            while parent and parent != '.':
                if parent in members and members[parent].issym():
                    raise ValueError(f'archive entry traverses symlink: {name}')
                parent = posixpath.dirname(parent)
        # network is generated on first boot; its defaults, not an already
        # materialized /etc/config/network, must exist in a fresh rootfs.
        for name in ('bin/busybox', 'sbin/procd', 'etc/uci-defaults/90-mu300', 'etc/init.d/mu300-vendor'):
            if name not in members or not members[name].isfile() or not members[name].size:
                raise ValueError(f'missing boot-critical file: {name}')
        if 'sbin/init' not in members:
            raise ValueError('missing sbin/init')
        if 'etc/openwrt_release' not in members:
            raise ValueError('missing etc/openwrt_release')
        release = archive.extractfile(members['etc/openwrt_release']).read().decode('utf-8', 'replace')
        if "DISTRIB_ID='ImmortalWrt'" not in release and 'DISTRIB_ID="ImmortalWrt"' not in release:
            raise ValueError("rootfs is not ImmortalWrt: etc/openwrt_release lacks DISTRIB_ID='ImmortalWrt'")
        # Readback checks cover the boot-critical regular files, unaffected by
        # device-specific hotspot/password/fstab edits during installation.
        with (stage / 'rootfs-critical.sha256').open('w', newline='\n') as checks:
            for name in ('bin/busybox', 'sbin/procd', 'etc/init.d/mu300-vendor'):
                digest = hashlib.sha256(archive.extractfile(members[name]).read()).hexdigest()
                checks.write(f'{digest}  {name}\n')
    # Space for vendor runtime, metadata and configuration; inode count is
    # explicit at format time, so a small card need not be limited to 1 inode/MiB.
    (stage / 'rootfs.requirements').write_text(
        f'{kib + max(kib // 4, 262144)} {len(members) + 16384}\n', encoding='ascii', newline='\n')


if __name__ == '__main__':
    manifest(sys.argv[1])
