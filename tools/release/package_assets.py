#!/usr/bin/env python3
"""Apply conservative size filters to release build outputs."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import zipfile

REMOVED_CANVASKIT_FILES = {
    f"canvaskit/{name}.{extension}"
    for name in ("skwasm", "skwasm_heavy", "wimp")
    for extension in ("js", "wasm")
} | {
    "canvaskit/canvaskit.js.symbols",
    "canvaskit/chromium/canvaskit.js.symbols",
    "canvaskit/webparagraph/canvaskit.js.symbols",
} | {f"canvaskit/{name}.js.symbols" for name in ("skwasm", "skwasm_heavy", "wimp")}


def _build_config_text(content: str) -> dict | None:
    match = re.search(r"_flutter\.buildConfig\s*=\s*(\{.*?\})\s*;", content, re.DOTALL)
    if match is None:
        return None
    try:
        value = json.loads(match.group(1))
    except json.JSONDecodeError:
        return None
    return value if isinstance(value, dict) else None


def _build_config(root: Path) -> dict | None:
    bootstrap = root / "flutter_bootstrap.js"
    if not bootstrap.is_file() or bootstrap.is_symlink():
        return None
    try:
        content = bootstrap.read_text(encoding="utf-8")
    except UnicodeError:
        return None
    return _build_config_text(content)


def is_canvas_kit_dart2js_build(root: Path) -> bool:
    config = _build_config(root)
    builds = config.get("builds") if config else None
    return (
        isinstance(builds, list)
        and bool(builds)
        and any(bool(build) for build in builds)
        and all(
            isinstance(build, dict)
            and (not build or (build.get("compileTarget") == "dart2js" and build.get("renderer") == "canvaskit"))
            for build in builds
        )
    )


def filter_web_assets(root: Path) -> list[str]:
    """Remove alternate renderer payload only when bootstrap proves it is unused."""
    if not is_canvas_kit_dart2js_build(root):
        return []

    if root.is_symlink():
        return []

    manifest_paths = (root / "flutter_service_worker.js", root / "flutter_service_worker.json")
    if any(manifest.is_symlink() for manifest in manifest_paths):
        return []
    for relative in REMOVED_CANVASKIT_FILES:
        path = root / relative
        if path.is_symlink() or any(parent.is_symlink() for parent in path.parents if parent != root.parent):
            return []

    referenced_assets = []
    for manifest in manifest_paths:
        if not manifest.is_file():
            continue
        content = manifest.read_text(encoding="utf-8")
        referenced_assets.extend(
            relative for relative in REMOVED_CANVASKIT_FILES
            if re.search(rf"['\"]{re.escape(relative)}['\"]\s*:", content)
        )
    if referenced_assets:
        return []

    removed = []
    for relative in sorted(REMOVED_CANVASKIT_FILES):
        path = root / relative
        if path.is_file() and not path.is_symlink():
            path.unlink()
            removed.append(relative)
    return removed


def verify_web_archive(archive_path: Path) -> int | None:
    """Check the compressed CanvasKit payload for confirmed dart2js archives."""
    with zipfile.ZipFile(archive_path) as archive:
        bootstrap_name = "flutter_bootstrap.js"
        try:
            bootstrap = archive.read(bootstrap_name).decode("utf-8")
        except (KeyError, UnicodeError):
            return None
        config = _build_config_text(bootstrap)
        builds = config.get("builds") if config else None
        eligible = (
            isinstance(builds, list)
            and bool(builds)
            and any(bool(build) for build in builds)
            and all(
                isinstance(build, dict)
                and (not build or (build.get("compileTarget") == "dart2js" and build.get("renderer") == "canvaskit"))
                for build in builds
            )
        )
        if not eligible:
            return None
        names = {info.filename for info in archive.infolist()}
        required = {
            "canvaskit/canvaskit.js", "canvaskit/canvaskit.wasm",
            "canvaskit/chromium/canvaskit.js", "canvaskit/chromium/canvaskit.wasm",
            "canvaskit/webparagraph/canvaskit.js", "canvaskit/webparagraph/canvaskit.wasm",
        }
        missing = required.difference(names)
        if missing:
            raise ValueError("Eligible CanvasKit archive is missing required JS/WASM files: " + ", ".join(sorted(missing)))
        size = sum(
            info.compress_size
            for info in archive.infolist()
            if info.filename.startswith("canvaskit/") and not info.is_dir()
        )
    limit = 7 * 1024 * 1024
    if size > limit:
        raise ValueError(f"CanvasKit subtree uses {size} compressed bytes; limit is {limit} bytes (7 MiB).")
    return size


def configure_android_arm64(example_dir: Path) -> Path:
    """Limit the generated Android app Gradle config to the release ABI."""
    gradle_files = [example_dir / "android/app/build.gradle.kts", example_dir / "android/app/build.gradle"]
    gradle = next((path for path in gradle_files if path.is_file()), None)
    if gradle is None:
        raise ValueError("Generated Android app Gradle file was not found.")
    text = gradle.read_text(encoding="utf-8")
    if "abiFilters" in text:
        configured_abis = [
            abi for abi in ("arm64-v8a", "armeabi-v7a", "x86", "x86_64", "riscv64")
            if abi in text
        ]
        if configured_abis != ["arm64-v8a"]:
            raise ValueError("Android Gradle config already has ABI filters that are not arm64-v8a only.")
        return gradle
    default_config = re.search(r"(?m)^([ \t]*)defaultConfig\s*\{", text)
    if default_config is None:
        raise ValueError(f"Could not find defaultConfig block in {gradle}.")
    indent = default_config.group(1) + "    "
    if gradle.suffix == ".kts":
        abi_block = f'\n{indent}ndk {{\n{indent}    abiFilters.clear()\n{indent}    abiFilters += "arm64-v8a"\n{indent}}}'
    else:
        abi_block = f'\n{indent}ndk {{ abiFilters.clear(); abiFilters.add("arm64-v8a") }}'
    text = text[: default_config.end()] + abi_block + text[default_config.end() :]
    gradle.write_text(text, encoding="utf-8")
    return gradle


def verify_arm64_apk(apk: Path) -> list[str]:
    with zipfile.ZipFile(apk) as archive:
        libraries = [name for name in archive.namelist() if name.startswith("lib/") and name.endswith(".so")]
    if not libraries:
        raise ValueError(f"APK contains no native libraries: {apk}")
    wrong = [name for name in libraries if not name.startswith("lib/arm64-v8a/")]
    if wrong:
        raise ValueError("APK contains native libraries outside arm64-v8a: " + ", ".join(wrong))
    required = {"lib/arm64-v8a/libapp.so", "lib/arm64-v8a/libflutter.so"}
    missing = required.difference(libraries)
    if missing:
        raise ValueError("APK is missing required arm64 native libraries: " + ", ".join(sorted(missing)))
    return libraries


def main() -> None:
    parser = argparse.ArgumentParser()
    subparsers = parser.add_subparsers(dest="command", required=True)
    web = subparsers.add_parser("web")
    web.add_argument("directory", type=Path)
    android = subparsers.add_parser("android-config")
    android.add_argument("example", type=Path)
    verify = subparsers.add_parser("verify-apk")
    verify.add_argument("apk", type=Path)
    web_verify = subparsers.add_parser("verify-web-zip")
    web_verify.add_argument("archive", type=Path)
    args = parser.parse_args()
    if args.command == "web":
        print("Removed: " + ", ".join(filter_web_assets(args.directory)))
    elif args.command == "android-config":
        print(configure_android_arm64(args.example))
    elif args.command == "verify-apk":
        print("Verified native libraries: " + ", ".join(verify_arm64_apk(args.apk)))
    else:
        size = verify_web_archive(args.archive)
        if size is None:
            print("Skipped CanvasKit size check: archive is not confirmed dart2js/CanvasKit.")
        else:
            print(f"Verified compressed CanvasKit subtree: {size} bytes (limit: 7340032 bytes).")


if __name__ == "__main__":
    main()
