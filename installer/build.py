"""Build the portable Tauri release on Windows x64 or Linux x86_64."""
import argparse
import json
import os
import platform
from pathlib import Path
import shutil
import subprocess
import sys
import urllib.request
import zipfile

from package_gui import sources, digest
from resources import asset

HERE = Path(__file__).resolve().parent


def run(*args, cwd=HERE):
    subprocess.run(list(map(str,args)),cwd=cwd,check=True)


def native_platform(system=None, machine=None):
    system = sys.platform if system is None else system
    machine = platform.machine() if machine is None else machine
    if system == 'win32' and machine.lower() in ('amd64', 'x86_64'):
        return 'windows-x64'
    if system.startswith('linux') and machine.lower() in ('x86_64', 'amd64'):
        return 'linux-x64'
    raise ValueError('Build natively on Windows x64 or Linux x86_64 (Rust 1.90, Node and Python required).')


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--skip-ui', action='store_true')
    p.add_argument('--adb-dir', type=Path, help='optional pre-fetched platform-tools directory')
    a = p.parse_args()
    target = native_platform()
    linux = target == 'linux-x64'
    from backend.online_shrink import helper_files
    helper_files()  # reject missing/stale native input before freezing a backend
    before = sources()
    npm = 'npm'
    if not a.skip_ui:
        run(npm,'ci','--no-audit','--no-fund','--registry=https://registry.npmjs.org',cwd=HERE/'ui')
        run(npm,'run','tauri','--','build','--no-bundle',cwd=HERE/'ui')
    work_base = Path(os.environ.get('IMMORTALWRT_TOOLS_WORK', str(HERE/'work')))
    work = work_base/('installer-backend-linux' if linux else 'installer-backend')
    run(sys.executable,'-m','PyInstaller','--noconfirm','--clean','--noupx','--optimize','2','--onedir','--console',
        '--name','immortalwrt-backend','--distpath',work/'dist','--workpath',work/'build','--specpath',work,
        '--hidden-import','lz4.block','--hidden-import','xml.etree.ElementTree','--hidden-import','xml.parsers.expat',
        '--hidden-import','tarfile','--hidden-import','gzip','--hidden-import','zlib','--hidden-import','lzma',
        '--hidden-import','bz2','--hidden-import','json','--hidden-import','http.server','--hidden-import','decimal',
        '--hidden-import','array',
        '--add-data', str(asset('storage-mu300.sh'))+os.pathsep+'.',
        '--add-data', str(HERE/'device/f2fs-online-arm64')+os.pathsep+'.',
        '--add-data', str(HERE/'device/build.json')+os.pathsep+'online-helper',
        '--collect-all','paramiko',HERE/'backend_entry.py')
    artifact = HERE/('artifacts/linux-x64' if linux else 'artifacts/windows')
    artifact.mkdir(parents=True,exist_ok=True)
    tools = artifact/('tools/linux' if linux else 'tools')
    tools.mkdir(parents=True,exist_ok=True)
    names = ('adb','NOTICE.txt') if linux else ('adb.exe','AdbWinApi.dll','AdbWinUsbApi.dll','NOTICE.txt')
    if a.adb_dir:
        for name in names:
            shutil.copy2(a.adb_dir/name, tools/('ADB-NOTICE.txt' if name=='NOTICE.txt' else name))
    else:
        dependency = json.loads((HERE/('platform-tools-linux.json' if linux else 'platform-tools.json')).read_text(encoding='utf-8'))
        cache = work_base/'installer-platform-tools'/('platform-tools-linux-pinned.zip' if linux else 'platform-tools-pinned.zip')
        cache.parent.mkdir(parents=True,exist_ok=True)
        if not cache.is_file() or digest(cache) != dependency['sha256']:
            urllib.request.urlretrieve(dependency['url'],cache)
        if digest(cache) != dependency['sha256']:
            raise ValueError('Platform-tools download checksum mismatch')
        with zipfile.ZipFile(cache) as archive:
            for name in names:
                (tools/('ADB-NOTICE.txt' if name=='NOTICE.txt' else name)).write_bytes(archive.read('platform-tools/'+name))
    if linux:
        (tools/'adb').chmod(0o755)
        executable = artifact/'ImmortalWrt-Installer'
        shutil.copy2(HERE/'ui/src-tauri/target/release/immortalwrt-installer',executable)
        executable.chmod(0o755)
    else:
        shutil.copy2(HERE/'ui/src-tauri/target/release/immortalwrt-installer.exe',artifact/'ImmortalWrt-Installer.exe')
    destination = tools/'backend'
    # Use a clean build directory so removed dependencies cannot survive a rebuild.
    if destination.exists():
        resolved = destination.resolve()
        if not resolved.is_relative_to(artifact.resolve()): raise ValueError('Invalid artifact target')
        shutil.rmtree(resolved)
    shutil.copytree(work/'dist/immortalwrt-backend',destination)
    if linux:
        (destination/'immortalwrt-backend').chmod(0o755)
    subprocess.run([str(tools/('adb' if linux else 'adb.exe')),'version'],check=True,stdout=subprocess.DEVNULL)
    if sources() != before:
        raise ValueError('Source changed during compilation; rebuild before packaging')
    files = {p.relative_to(artifact).as_posix():digest(p) for p in artifact.rglob('*') if p.is_file() and p != artifact/'build.json'}
    (artifact/'build.json').write_text(json.dumps({'protocol':1,'platform':target,'source':before,'files':files},indent=2)+'\n',encoding='utf-8')
    print(artifact)


if __name__ == '__main__':
    main()
