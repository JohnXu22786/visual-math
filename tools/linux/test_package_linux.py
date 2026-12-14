import importlib.util
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch


SCRIPT = Path(__file__).with_name("package_linux.py")
SPEC = importlib.util.spec_from_file_location("package_linux", SCRIPT)
package_linux = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(package_linux)

LINK_SPEC = importlib.util.spec_from_file_location(
    "link_appdir_webkit", SCRIPT.with_name("link_appdir_webkit.py")
)
link_appdir_webkit = importlib.util.module_from_spec(LINK_SPEC)
assert LINK_SPEC.loader is not None
LINK_SPEC.loader.exec_module(link_appdir_webkit)
VALIDATOR_SPEC = importlib.util.spec_from_file_location(
    "validate_appdir", SCRIPT.with_name("validate_appdir.py")
)
validate_appdir = importlib.util.module_from_spec(VALIDATOR_SPEC)
assert VALIDATOR_SPEC.loader is not None
VALIDATOR_SPEC.loader.exec_module(validate_appdir)


class DebianVersionTests(unittest.TestCase):
    def test_release_and_prerelease_tags_become_valid_debian_versions(self):
        self.assertEqual(package_linux.debian_version("v1.2.3"), "1.2.3")
        self.assertEqual(package_linux.debian_version("v1.2.3-rc.2"), "1.2.3~cdccdbnab2a")
        self.assertEqual(package_linux.debian_version("1.2.3-beta.1+build.4"), "1.2.3~cdbmdbpdcedblab1aa+build...d4")
        self.assertEqual(package_linux.debian_version("v1.2.3-rc-+build-"), "1.2.3~cdccdbndaaaa+build.h")
        dash_tag = package_linux.debian_version("v1.2.3-rc-1")
        dot_tag = package_linux.debian_version("v1.2.3-rc.h1")
        leading_zero_tag = package_linux.debian_version("v1.2.3-rc01")
        digit_tag = package_linux.debian_version("v1.2.3-rc1")
        self.assertNotEqual(dash_tag, dot_tag)
        package_linux.subprocess.run(["dpkg", "--compare-versions", digit_tag, "ne", leading_zero_tag], check=True)
        rc2 = package_linux.debian_version("v1.2.3-rc.2")
        rc10 = package_linux.debian_version("v1.2.3-rc.10")
        package_linux.subprocess.run(["dpkg", "--compare-versions", rc2, "lt", rc10], check=True)
        numeric_prerelease = package_linux.debian_version("v1.2.3-2")
        alpha_prerelease = package_linux.debian_version("v1.2.3-alpha")
        alpha_numeric = package_linux.debian_version("v1.2.3-alpha.2")
        alpha_text = package_linux.debian_version("v1.2.3-alpha.beta")
        package_linux.subprocess.run(["dpkg", "--compare-versions", numeric_prerelease, "lt", alpha_prerelease], check=True)
        package_linux.subprocess.run(["dpkg", "--compare-versions", alpha_numeric, "lt", alpha_text], check=True)
        rc1 = package_linux.debian_version("v1.2.3-rc1")
        rca = package_linux.debian_version("v1.2.3-rca")
        alphab = package_linux.debian_version("v1.2.3-alphab")
        alpha1 = package_linux.debian_version("v1.2.3-alpha.1")
        package_linux.subprocess.run(["dpkg", "--compare-versions", rc1, "lt", rca], check=True)
        package_linux.subprocess.run(["dpkg", "--compare-versions", alpha1, "lt", alphab], check=True)
        alpha_build = package_linux.debian_version("v1.2.3-alpha+build")
        alpha_next = package_linux.debian_version("v1.2.3-alpha.1")
        package_linux.subprocess.run(["dpkg", "--compare-versions", alpha_build, "lt", alpha_next], check=True)

    def test_invalid_or_placeholder_tags_are_rejected(self):
        for tag in ("", "main", "v0.0.0", "v1.2", "v1.2.3/foo", "v1.2.3-01", "v1.2.3-rc..1"):
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                package_linux.debian_version(tag)

    def test_deb_contains_application_icon_desktop_and_declared_runtime_dependencies(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle = root / "bundle"
            bundle.mkdir()
            (bundle / "visual_math_example").write_text("#!/bin/sh\nexit 0\n")
            (bundle / "lib").mkdir()
            (bundle / "lib/libdartjni.so").write_text("unused Android FFI plugin")
            icon = root / "icon.png"
            icon.write_bytes(b"png")
            deb_root = package_linux.create_deb_tree(bundle, icon, root / "tree", "1.2.3~rc.1")
            control = (deb_root / "DEBIAN/control").read_text()
            self.assertIn("Version: 1.2.3~rc.1", control)
            self.assertIn("libwebkit2gtk-4.1-0", control)
            self.assertIn("libgles2", control)
            self.assertTrue((deb_root / "usr/share/applications/visual-math.desktop").is_file())
            self.assertTrue((deb_root / "usr/share/icons/hicolor/512x512/apps/visual-math.png").is_file())
            self.assertTrue((deb_root / "opt/visual-math/visual_math_example").is_file())
            self.assertFalse((deb_root / "opt/visual-math/lib/libdartjni.so").exists())

    def test_portable_bundle_rejects_symlinks_that_escape_the_bundle(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle = root / "bundle"
            bundle.mkdir()
            (bundle / "visual_math_example").write_text("#!/bin/sh\nexit 0\n")
            (bundle / "external-data").symlink_to(root / "outside")
            icon = root / "icon.png"
            icon.write_bytes(b"png")
            with self.assertRaisesRegex(ValueError, "inside the portable application"):
                package_linux.create_flatpak_source(bundle, icon, root / "source")

    def test_portable_bundle_rejects_absolute_symlinks_even_when_they_resolve_inside(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle = root / "bundle"
            bundle.mkdir()
            (bundle / "visual_math_example").write_text("#!/bin/sh\nexit 0\n")
            (bundle / "asset").write_text("app asset")
            (bundle / "absolute-asset").symlink_to(bundle / "asset")
            icon = root / "icon.png"
            icon.write_bytes(b"png")
            with self.assertRaisesRegex(ValueError, "must stay relative"):
                package_linux.create_appdir(bundle, icon, root / "AppDir", "1.2.3")

    def test_appdir_declares_host_webkit_requirement(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            bundle = root / "bundle"
            bundle.mkdir()
            (bundle / "visual_math_example").write_text("#!/bin/sh\nexit 0\n")
            (bundle / "lib").mkdir()
            icon = root / "icon.png"
            icon.write_bytes(b"png")
            gles = root / "libGLESv2.so.2"
            gles.write_text("GLES runtime")
            with patch.object(package_linux, "find_runtime_library", return_value=gles):
                appdir = package_linux.create_appdir(bundle, icon, root / "AppDir", "1.2.3")
            self.assertTrue((appdir / "usr/share/applications/visual-math.desktop").is_file())
            self.assertTrue((appdir / "usr/lib/libGLESv2.so.2").is_file())
            apprun = (appdir / "AppRun").read_text()
            self.assertIn("starts without WebKitGTK", apprun)
            self.assertIn("sudo apt install libwebkit2gtk-4.1-0", apprun)
            self.assertIn("/sbin/ldconfig /usr/sbin/ldconfig", apprun)
            self.assertIn("could not be checked because ldconfig is unavailable", apprun)

    def test_appimage_removes_bundled_webkit_runtime(self):
        with tempfile.TemporaryDirectory() as temp:
            appdir = Path(temp) / "AppDir"
            library_dir = appdir / "usr/lib"
            library_dir.mkdir(parents=True)
            for name in link_appdir_webkit.LIBRARIES:
                (library_dir / name).write_text("runtime library")
            link_appdir_webkit.link_webkit_libraries(appdir)
            for name in link_appdir_webkit.LIBRARIES:
                self.assertFalse((library_dir / name).exists())
            validate_appdir.validate(appdir)


if __name__ == "__main__":
    unittest.main()
