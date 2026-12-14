#!/usr/bin/env python3
"""Build standalone Debian and AppImage layouts from Flutter's Linux bundle."""

from __future__ import annotations

import argparse
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

APP = "visual-math"
EXECUTABLE = "visual_math_example"
ICON_NAME = "visual-math.png"
PRERELEASE_CHARACTERS = "-0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"


def encode_prerelease(prerelease: str) -> str:
    """Encode SemVer identifiers with Debian-safe, order-preserving tokens."""
    encoded = []
    for identifier in prerelease.split("."):
        if identifier.isdigit():
            encoded.append("b" + identifier + "a")
            continue
        characters = []
        for character in identifier:
            rank = PRERELEASE_CHARACTERS.index(character)
            characters.append(f"d{chr(ord('a') + rank // 26)}{chr(ord('a') + rank % 26)}")
        encoded.append("c" + "".join(characters) + "a")
    return "".join(encoded)


def debian_version(tag: str) -> str:
    """Convert a semantic version tag to a Debian-comparable package version."""
    value = tag.removeprefix("refs/tags/").removeprefix("v")
    identifiers = r"[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*"
    match = re.fullmatch(
        rf"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)"
        rf"(?:-({identifiers}))?(?:\+({identifiers}))?",
        value,
    )
    if not match or value == "0.0.0":
        raise ValueError(f"Release tag must contain a non-placeholder semantic version: {tag!r}")
    major, minor, patch, prerelease, build = match.groups()
    if prerelease and any(
        identifier.isdigit() and len(identifier) > 1 and identifier.startswith("0")
        for identifier in prerelease.split(".")
    ):
        raise ValueError(f"Numeric prerelease identifiers cannot have leading zeroes: {tag!r}")
    result = f"{major}.{minor}.{patch}"
    if prerelease:
        result += "~" + encode_prerelease(prerelease)
    if build:
        escaped = "".join(
            ".." if character == "." else ".h" if character == "-" else f".d{character}" if character.isdigit() else character
            for character in build
        )
        if prerelease:
            result += "a"
        result += f"+{escaped}"
    return result


def require_bundle(bundle: Path, icon: Path) -> None:
    if not (bundle / EXECUTABLE).is_file():
        raise ValueError(f"Flutter Linux bundle is missing {EXECUTABLE}: {bundle}")
    if not icon.is_file():
        raise ValueError(f"Application icon is missing: {icon}")
    resolved_root = bundle.resolve(strict=True)
    validate_symlinks(bundle, resolved_root)


def validate_symlinks(tree: Path, root: Path) -> None:
    for path in tree.rglob("*"):
        if path.is_symlink():
            target = path.readlink()
            if target.is_absolute() or not path.resolve(strict=False).is_relative_to(root):
                raise ValueError(f"Bundle symlink must stay relative and inside the portable application: {path} -> {target}")


def copy_bundle(bundle: Path, destination: Path) -> None:
    """Copy the runnable Linux bundle and remove build-machine RPATHs."""
    # Flutter includes this Android-only FFI plugin because Android plugins
    # declare it transitively; the Linux app does not import package:jni.
    shutil.copytree(
        bundle,
        destination,
        dirs_exist_ok=True,
        symlinks=True,
        ignore=shutil.ignore_patterns("libdartjni.so"),
    )
    validate_symlinks(destination, destination.resolve(strict=True))
    for path in destination.rglob("*"):
        if path.is_symlink() or not path.is_file():
            continue
        try:
            with path.open("rb") as file:
                if file.read(4) != b"\x7fELF":
                    continue
        except OSError:
            continue
        rpath = "$ORIGIN/lib" if path.name == EXECUTABLE else "$ORIGIN"
        sanitize_elf(path, rpath)


def sanitize_elf(path: Path, rpath: str) -> None:
    subprocess.run(["patchelf", "--set-rpath", rpath, str(path)], check=True)


def find_runtime_library(name: str) -> Path:
    candidates = []
    for directory in os.environ.get("LD_LIBRARY_PATH", "").split(os.pathsep):
        if directory:
            candidates.extend(Path(directory).glob(name))
    for directory in (Path("/lib/x86_64-linux-gnu"), Path("/usr/lib/x86_64-linux-gnu"), Path("/lib"), Path("/usr/lib")):
        candidates.extend(directory.glob(name))
    if shutil.which("ldconfig"):
        output = subprocess.run(["ldconfig", "-p"], check=True, capture_output=True, text=True).stdout
        for line in output.splitlines():
            if line.lstrip().startswith(name + " ") and "=>" in line:
                candidates.append(Path(line.rsplit("=>", 1)[1].strip()))
    for path in candidates:
        if path.is_file():
            return path.resolve(strict=True)
    raise ValueError(f"Required Linux runtime library was not found: {name}")


def dependencies() -> str:
    return ", ".join((
        "libc6 (>= 2.39)", "libgcc-s1", "libglib2.0-0 | libglib2.0-0t64",
        "libgtk-3-0 | libgtk-3-0t64",
        "libwebkit2gtk-4.1-0", "libsecret-1-0", "libstdc++6",
        "libepoxy0", "libgles2", "libfontconfig1", "libfreetype6",
    ))


def create_deb_tree(bundle: Path, icon: Path, root: Path, version: str) -> Path:
    """Create the deterministic filesystem tree used to assemble the .deb."""
    require_bundle(bundle, icon)
    root.mkdir(parents=True, exist_ok=True)
    copy_bundle(bundle, root / "opt/visual-math")
    control_dir = root / "DEBIAN"
    control_dir.mkdir(exist_ok=True)
    control_dir.chmod(0o755)
    (control_dir / "control").write_text(
        "Package: visual-math\n"
        f"Version: {version}\n"
        "Section: science\nPriority: optional\nArchitecture: amd64\n"
        f"Depends: {dependencies()}\n"
        "Maintainer: Visual Math contributors\n"
        "Description: Interactive 2D and 3D mathematical workspace\n"
        " Visual Math provides formula editing, graphing and 3D geometry.\n",
        encoding="utf-8",
    )
    desktop = (
        "[Desktop Entry]\nType=Application\nName=Visual Math\n"
        "Comment=Interactive graphing and 3D geometry workspace\n"
        "Exec=/opt/visual-math/visual_math_example\nIcon=visual-math\n"
        "Terminal=false\nCategories=Education;Science;Math;\nStartupNotify=true\n"
    )
    desktop_dir = root / "usr/share/applications"
    desktop_dir.mkdir(parents=True, exist_ok=True)
    (desktop_dir / "visual-math.desktop").write_text(desktop, encoding="utf-8")
    icon_dir = root / "usr/share/icons/hicolor/512x512/apps"
    icon_dir.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(icon, icon_dir / ICON_NAME)
    return root


def create_appdir(bundle: Path, icon: Path, appdir: Path, version: str) -> Path:
    require_bundle(bundle, icon)
    appdir.mkdir(parents=True, exist_ok=True)
    copy_bundle(bundle, appdir / "usr")
    gles_library = find_runtime_library("libGLESv2.so.2")
    gles_target = appdir / "usr/lib/libGLESv2.so.2"
    gles_target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(gles_library, gles_target)
    with gles_target.open("rb") as file:
        if file.read(4) == b"\x7fELF":
            sanitize_elf(gles_target, "$ORIGIN")
    icon_dir = appdir / "usr/share/icons/hicolor/512x512/apps"
    icon_dir.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(icon, icon_dir / ICON_NAME)
    desktop = (
        "[Desktop Entry]\nType=Application\nName=Visual Math\n"
        "Comment=Interactive graphing and 3D geometry workspace\n"
        "Exec=visual_math_example\nIcon=visual-math\nTerminal=false\n"
        "Categories=Education;Science;Math;\nStartupNotify=true\n"
    )
    (appdir / "visual-math.desktop").write_text(desktop, encoding="utf-8")
    desktop_dir = appdir / "usr/share/applications"
    desktop_dir.mkdir(parents=True, exist_ok=True)
    (desktop_dir / "visual-math.desktop").write_text(desktop, encoding="utf-8")
    shutil.copyfile(icon, appdir / ICON_NAME)
    (appdir / "AppRun").write_text(
        "#!/bin/sh\n"
        "HERE=$(CDPATH= cd -- \"$(dirname -- \"$0\")\" && pwd)\n"
        "export LD_LIBRARY_PATH=\"$HERE/usr/lib:$HERE/usr/lib/x86_64-linux-gnu\"\n"
        "ldconfig_bin=$(command -v ldconfig 2>/dev/null || true)\n"
        "if [ -z \"$ldconfig_bin\" ]; then\n"
        "  for candidate in /sbin/ldconfig /usr/sbin/ldconfig; do\n"
        "    if [ -x \"$candidate\" ]; then ldconfig_bin=$candidate; break; fi\n"
        "  done\n"
        "fi\n"
        "webkit_available=false\n"
        "for library in /lib/x86_64-linux-gnu/libwebkit2gtk-4.1.so.0 /usr/lib/x86_64-linux-gnu/libwebkit2gtk-4.1.so.0 /lib64/libwebkit2gtk-4.1.so.0 /usr/lib64/libwebkit2gtk-4.1.so.0 /lib/libwebkit2gtk-4.1.so.0 /usr/lib/libwebkit2gtk-4.1.so.0; do\n"
        "  if [ -e \"$library\" ]; then webkit_available=true; break; fi\n"
        "done\n"
        "if [ \"$webkit_available\" = false ] && [ -n \"$ldconfig_bin\" ] && \"$ldconfig_bin\" -p 2>/dev/null | grep -q 'libwebkit2gtk-4.1.so.0'; then\n"
        "  webkit_available=true\n"
        "fi\n"
        "if [ \"$webkit_available\" = false ]; then\n"
        "  if [ -n \"$ldconfig_bin\" ]; then\n"
        "    echo 'Visual Math AppImage starts without WebKitGTK, but needs system WebKitGTK 4.1 for full functionality.' >&2\n"
        "  else\n"
        "    echo 'Visual Math AppImage starts; WebKitGTK 4.1 could not be checked because ldconfig is unavailable.' >&2\n"
        "  fi\n"
        "  echo 'On Debian/Ubuntu run: sudo apt install libwebkit2gtk-4.1-0' >&2\n"
        "  echo 'On other distributions install WebKitGTK 4.1, or use the Flatpak build.' >&2\n"
        "fi\n"
        "exec \"$HERE/usr/visual_math_example\" \"$@\"\n",
        encoding="utf-8",
    )
    (appdir / "AppRun").chmod(0o755)
    return appdir


def create_flatpak_source(bundle: Path, icon: Path, source: Path) -> Path:
    require_bundle(bundle, icon)
    source.mkdir(parents=True, exist_ok=True)
    copy_bundle(bundle, source)
    (source / "visual-math.desktop").write_text(
        "[Desktop Entry]\nType=Application\nName=Visual Math\n"
        "Comment=Interactive graphing and 3D geometry workspace\n"
        "Exec=visual_math_example\nIcon=org.johnxu.VisualMath\nTerminal=false\n"
        "Categories=Education;Science;Math;\nStartupNotify=true\n",
        encoding="utf-8",
    )
    shutil.copyfile(icon, source / "org.johnxu.VisualMath.png")
    (source / "visual-math-launcher").write_text(
        "#!/bin/sh\nexec /app/visual_math_example \"$@\"\n",
        encoding="utf-8",
    )
    (source / "visual-math-launcher").chmod(0o755)
    return source


def build_deb(bundle: Path, icon: Path, output: Path, version: str) -> None:
    with tempfile.TemporaryDirectory(prefix="visual-math-deb-") as temp:
        tree = create_deb_tree(bundle, icon, Path(temp) / "root", version)
        output.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(["dpkg-deb", "--root-owner-group", "--build", str(tree), str(output)], check=True)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bundle", type=Path, required=True)
    parser.add_argument("--icon", type=Path, required=True)
    parser.add_argument("--tag", required=True)
    commands = parser.add_subparsers(dest="format", required=True)
    deb = commands.add_parser("deb")
    deb.add_argument("--output", type=Path, required=True)
    appdir = commands.add_parser("appdir")
    appdir.add_argument("--output", type=Path, required=True)
    flatpak_source = commands.add_parser("flatpak-source")
    flatpak_source.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    version = debian_version(args.tag)
    if args.format == "deb":
        build_deb(args.bundle, args.icon, args.output, version)
    elif args.format == "appdir":
        create_appdir(args.bundle, args.icon, args.output, version)
    else:
        create_flatpak_source(args.bundle, args.icon, args.output)


if __name__ == "__main__":
    main()
