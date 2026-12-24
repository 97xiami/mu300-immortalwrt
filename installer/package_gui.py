"""Fingerprint source-owned installer inputs for native artifact builds."""
import hashlib
import os
from pathlib import Path

HERE = Path(__file__).resolve().parent


def digest(path):
    h = hashlib.sha256()
    with open(path, 'rb') as stream:
        for chunk in iter(lambda: stream.read(1 << 20), b''): h.update(chunk)
    return h.hexdigest()


def sources():
    paths = [HERE/n for n in ('backend_entry.py','build.py','package_gui.py','resources.py',
                              'platform-tools.json','platform-tools-linux.json','requirements-build.txt','GUIDE.md')]
    paths += list((HERE/'backend').glob('*.py'))
    paths += [p for p in (HERE/'runtime').rglob('*') if p.is_file() and '__pycache__' not in p.parts]
    paths += [HERE/'device'/n for n in ('f2fs-online.c','test-f2fs-online.c','f2fs-online-arm64','build.json')]
    paths += [HERE/'build-online-helper.py']
    paths += [p for p in (HERE/'ui/src').rglob('*') if p.is_file()]
    paths += [HERE/'ui'/n for n in ('package.json','package-lock.json','vite.config.ts','tailwind.config.js',
                                    'postcss.config.js','tsconfig.json','index.html','rust-toolchain.toml')]
    paths += [HERE/'ui/src-tauri'/n for n in ('Cargo.toml','Cargo.lock','build.rs','tauri.conf.json',
                                              'src/main.rs','src/distribution.rs','capabilities/default.json',
                                              'icons/icon.ico','icons/icon.png')]
    # Native Windows and Linux checkouts must identify the same source revision.
    text = {'.py','.ts','.tsx','.json','.toml','.rs','.js','.html','.md','.css','.lock','.txt','.c','.sh'}
    return {os.path.relpath(p,HERE).replace('\\','/'): hashlib.sha256(p.read_bytes().replace(b'\r\n', b'\n')).hexdigest()
            if p.suffix in text else digest(p) for p in sorted(paths)}
