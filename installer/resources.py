"""Source-owned host assets; no neighbouring firmware checkout is required."""
from pathlib import Path

HERE = Path(__file__).resolve().parent
ASSETS = {
    'storage-mu300.sh': HERE / 'runtime/storage-mu300.sh',
}


def asset(name):
    path = ASSETS[name]
    if not path.is_file():
        raise ValueError('Missing source-owned installer asset: ' + name)
    return path
