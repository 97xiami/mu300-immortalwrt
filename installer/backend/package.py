"""Content identity permits moved directories and compatible repair releases."""
import json
from pathlib import Path
import re

from .state import sha


def safe_file(root, name):
    path = (root / name).resolve()
    if not path.is_relative_to(root.resolve()) or not path.is_file():
        raise ValueError('Missing or unsafe package file / 安装包文件缺失或路径不安全: ' + name)
    return path


def locate_package(directory):
    """Normalize a user-selected root or payload folder, never search CWD."""
    selected = Path(directory).expanduser().resolve()
    if not selected.is_dir():
        raise ValueError('Select a fully extracted package folder, not a ZIP / 请选择完整解压的安装包目录，不能选择 ZIP: ' + str(selected))

    def has_layout(root):
        return (root/'desktop/manifest.json').is_file()

    # An incomplete root is still this package: report its missing file rather
    # than choosing another release nested inside it.
    def is_package(root):
        return has_layout(root) or (root/'ImmortalWrt-Installer.py').is_file() or (root/'files/device-profile.json').is_file()

    if is_package(selected):
        return selected
    if selected.name in ('files', 'desktop'):
        selected = selected.parent
    if is_package(selected):
        return selected
    candidates = [p for p in selected.iterdir() if p.is_dir() and
                  (has_layout(p) or (p/'files/device-profile.json').is_file())]
    if len(candidates) == 1:
        return candidates[0].resolve()
    if candidates:
        raise ValueError('Multiple installer packages found; select the exact release folder / 此目录包含多个安装包，请明确选择其中一个安装包目录')
    raise ValueError('No extracted MU300 installer package found; select the folder containing ImmortalWrt-Installer.py and desktop / 未找到解压后的 MU300 安装包，请选择包含 ImmortalWrt-Installer.py 和 desktop 的目录: ' + str(selected))


def inspect_package(directory):
    root = locate_package(directory)
    mu = root / 'desktop/manifest.json'
    if not mu.is_file():
        if (root/'files/device-profile.json').is_file():
            raise ValueError('E5 packages are no longer supported; select a MU300 package / 已移除 E5 机型支持，请选择 MU300 安装包')
        raise ValueError('Missing desktop/manifest.json; only MU300 packages are supported / 缺少 desktop/manifest.json，仅支持 MU300 安装包')
    if (root/'files/device-profile.json').is_file():
        raise ValueError('Unsupported E5 package layout / 不支持包含 E5 设备配置的安装包')
    manifest = json.loads(mu.read_text(encoding='utf-8'))
    if not isinstance(manifest, dict) or manifest.get('format') != 3:
        raise ValueError('Unsupported package manifest format; expected a plain MU300 firmware directory (format 3) / 安装包清单格式不受支持，需要 format 3 的纯固件目录')
    if 'magisk' in manifest or 'magisk_layout' in manifest:
        raise ValueError('Magisk/package manifests are no longer supported; use the plain firmware directory / 已移除 Magisk 等打包格式，请使用纯固件目录')
    payload = manifest.get('payload')
    desktop = manifest.get('desktop')
    required_payload = ('boot-linux.img', 'mu300-immortalwrt.tar.gz', 'busybox',
                        'rootfs-critical.sha256', 'rootfs.requirements')
    if not isinstance(payload, dict) or set(payload) != set(required_payload):
        raise ValueError('Package payload metadata must list exactly boot-linux.img, mu300-immortalwrt.tar.gz, busybox, rootfs-critical.sha256 and rootfs.requirements / 安装包 payload 元数据不完整')
    if not isinstance(desktop, dict) or not desktop:
        raise ValueError('Package desktop checksum list is missing / 安装包缺少 desktop 校验清单')
    for required in ('ImmortalWrt-Installer.py', 'desktop/installer.py', 'desktop/files/boot/repair/manifest.json'):
        if required not in desktop:
            raise ValueError('Package desktop file is not covered by checksums / 安装包缺少校验覆盖的文件: ' + required)
    checks = {**payload, **desktop}
    adapter, layout, kernel = 'mu300', 'mu300root-container', manifest.get('kernel')
    if not isinstance(kernel, str) or not kernel:
        raise ValueError('Package kernel series is missing / 安装包缺少内核系列标识')
    for name, expected in checks.items():
        if (not isinstance(expected, str) or not re.fullmatch('[a-f0-9]{64}', expected) or
                sha(safe_file(root, name)) != expected):
            raise ValueError('Package checksum mismatch / 安装包校验失败: ' + name)
    payloads = {name: payload[name] for name in required_payload}
    payloads.update({name: desktop[name] for name in desktop
                     if name.startswith('desktop/files/boot/repair/')})
    if not (root/'ImmortalWrt-Installer.py').is_file():
        raise ValueError('Missing compatible Python entry / 缺少兼容安装入口')
    package = {'protocol': 1, 'adapter': adapter, 'profile': 'mu300-family', 'layout': layout, 'kernel': kernel,
               'payloads': payloads, 'path': str(root), 'name': root.name}
    release_file = root/'desktop/release.json'
    if 'desktop/release.json' in desktop and release_file.is_file():
        release_data = json.loads(release_file.read_text(encoding='utf-8'))
        package['release_version'] = release_data['image_version']
    return package
