#!/usr/bin/env python3
"""Reject AppImage symlinks that point outside the extracted application."""

import sys
from pathlib import Path


def validate(root: Path) -> None:
    root = root.resolve(strict=True)
    for path in root.rglob("*"):
        if not path.is_symlink():
            continue
        target = path.readlink()
        if target.is_absolute() or not path.resolve(strict=False).is_relative_to(root):
            raise ValueError(f"AppImage symlink escapes its bundle: {path} -> {target}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: validate_appdir.py EXTRACTED_APPDIR")
    validate(Path(sys.argv[1]))
