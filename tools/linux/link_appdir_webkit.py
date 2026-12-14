#!/usr/bin/env python3
"""Remove WebKitGTK from AppDir so the AppImage uses the host runtime."""

import argparse
import shutil
from pathlib import Path


LIBRARIES = ("libwebkit2gtk-4.1.so.0", "libjavascriptcoregtk-4.1.so.0")


def link_webkit_libraries(appdir: Path) -> None:
    """Remove both WebKit library sonames and helper directories from AppDir."""
    for directory in (appdir / "usr/lib", appdir / "usr/lib/x86_64-linux-gnu"):
        if not directory.exists():
            continue
        for pattern in (*LIBRARIES, "libwebkit2gtk-4.1.so.0.*", "libjavascriptcoregtk-4.1.so.0.*"):
            for path in directory.glob(pattern):
                path.unlink()
        helper_dir = directory / "webkit2gtk-4.1"
        if helper_dir.is_dir():
            shutil.rmtree(helper_dir)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("appdir", type=Path)
    args = parser.parse_args()
    link_webkit_libraries(args.appdir)
