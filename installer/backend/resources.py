"""Resolve one selected runtime layout, without fallback to another repository."""
from pathlib import Path
import sys


def resource(name):
    if getattr(sys, 'frozen', False):
        path = Path(sys._MEIPASS) / name
    else:
        # Standalone CLI export copies runtime helpers beside this module.
        beside = Path(__file__).parent / name
        if beside.is_file():
            return beside
        import importlib.util
        source = Path(__file__).resolve().parents[1] / 'resources.py'
        spec = importlib.util.spec_from_file_location('immortalwrt_tools_assets', source)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module.asset(name)
    if not path.is_file():
        raise ValueError('Installer runtime asset is missing: ' + name)
    return path
