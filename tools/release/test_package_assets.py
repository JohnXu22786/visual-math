import importlib.util
from pathlib import Path
import tempfile
import unittest
import zipfile

SCRIPT = Path(__file__).with_name("package_assets.py")
SPEC = importlib.util.spec_from_file_location("package_assets", SCRIPT)
package_assets = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(package_assets)


class WebAssetFilterTests(unittest.TestCase):
    def test_filters_only_unused_alternate_renderer_payload_for_confirmed_canvas_kit_build(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "flutter_bootstrap.js").write_text(
                '_flutter.buildConfig = {"builds":[{"compileTarget":"dart2js","renderer":"canvaskit"},{}]};',
                encoding="utf-8",
            )
            (root / "flutter_service_worker.js").write_text(
                'const RESOURCES = {"canvaskit/canvaskit.wasm": "hash"};',
                encoding="utf-8",
            )
            for relative in package_assets.REMOVED_CANVASKIT_FILES | {
                "canvaskit/canvaskit.wasm", "canvaskit/chromium/canvaskit.wasm",
                "canvaskit/webparagraph/canvaskit.wasm", "main.dart.js", "assets/fonts/math.ttf",
            }:
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"asset")
            removed = package_assets.filter_web_assets(root)
            self.assertEqual(set(removed), package_assets.REMOVED_CANVASKIT_FILES)
            self.assertTrue((root / "canvaskit/canvaskit.wasm").is_file())
            self.assertTrue((root / "canvaskit/chromium/canvaskit.wasm").is_file())
            self.assertTrue((root / "canvaskit/webparagraph/canvaskit.wasm").is_file())
            self.assertTrue((root / "main.dart.js").is_file())
            self.assertTrue((root / "assets/fonts/math.ttf").is_file())
            manifest = (root / "flutter_service_worker.js").read_text(encoding="utf-8")
            self.assertIn("canvaskit/canvaskit.wasm", manifest)
            self.assertFalse((root / "canvaskit/canvaskit.js.symbols").exists())
            self.assertFalse((root / "canvaskit/chromium/canvaskit.js.symbols").exists())
            self.assertFalse((root / "canvaskit/webparagraph/canvaskit.js.symbols").exists())

    def test_archive_size_decreases_for_confirmed_build(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "web"
            root.mkdir()
            (root / "flutter_bootstrap.js").write_text(
                '_flutter.buildConfig = {"builds":[{"compileTarget":"dart2js","renderer":"canvaskit"}]};',
                encoding="utf-8",
            )
            for relative in package_assets.REMOVED_CANVASKIT_FILES | {"main.dart.js"}:
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"payload" * 1024)
            before = root.parent / "before.zip"
            after = root.parent / "after.zip"
            self._write_archive(root, before)
            package_assets.filter_web_assets(root)
            self._write_archive(root, after)
            self.assertLess(after.stat().st_size, before.stat().st_size)

    @staticmethod
    def _write_archive(root, archive_path):
        with zipfile.ZipFile(archive_path, "w", compression=zipfile.ZIP_STORED) as archive:
            for path in root.rglob("*"):
                if path.is_file():
                    archive.write(path, path.relative_to(root).as_posix())

    def test_invalid_utf8_bootstrap_preserves_assets(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "web"
            root.mkdir()
            (root / "flutter_bootstrap.js").write_bytes(b"\xff\xfe")
            asset = root / "canvaskit/skwasm.wasm"
            asset.parent.mkdir()
            asset.write_bytes(b"keep")
            self.assertEqual(package_assets.filter_web_assets(root), [])
            self.assertEqual(asset.read_bytes(), b"keep")

    def test_symlinked_bootstrap_does_not_authorize_filtering(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "web"
            root.mkdir()
            source = Path(temp) / "bootstrap.js"
            source.write_text(
                '_flutter.buildConfig = {"builds":[{"compileTarget":"dart2js","renderer":"canvaskit"}]};',
                encoding="utf-8",
            )
            (root / "flutter_bootstrap.js").symlink_to(source)
            asset = root / "canvaskit/skwasm.wasm"
            asset.parent.mkdir()
            asset.write_bytes(b"keep")
            self.assertEqual(package_assets.filter_web_assets(root), [])
            self.assertEqual(asset.read_bytes(), b"keep")

    def test_symlinked_target_fails_filter_closed(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "web"
            outside = Path(temp) / "outside.wasm"
            root.mkdir()
            (root / "flutter_bootstrap.js").write_text(
                '_flutter.buildConfig = {"builds":[{"compileTarget":"dart2js","renderer":"canvaskit"}]};',
                encoding="utf-8",
            )
            (root / "canvaskit").mkdir()
            outside.write_bytes(b"keep")
            (root / "canvaskit/skwasm.wasm").symlink_to(outside)
            other = root / "canvaskit/wimp.wasm"
            other.write_bytes(b"also keep")
            self.assertEqual(package_assets.filter_web_assets(root), [])
            self.assertEqual(outside.read_bytes(), b"keep")
            self.assertEqual(other.read_bytes(), b"also keep")

    def test_symlinked_canvaskit_directory_is_preserved(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp) / "web"
            outside = Path(temp) / "outside"
            root.mkdir()
            outside.mkdir()
            (root / "flutter_bootstrap.js").write_text(
                '_flutter.buildConfig = {"builds":[{"compileTarget":"dart2js","renderer":"canvaskit"}]};',
                encoding="utf-8",
            )
            (outside / "skwasm.wasm").write_bytes(b"keep")
            (root / "canvaskit").symlink_to(outside, target_is_directory=True)
            self.assertEqual(package_assets.filter_web_assets(root), [])
            self.assertEqual((outside / "skwasm.wasm").read_bytes(), b"keep")

    def test_archive_size_limit_checks_only_confirmed_canvas_kit_builds(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            archive_path = root / "eligible.zip"
            with zipfile.ZipFile(archive_path, "w", compression=zipfile.ZIP_STORED) as archive:
                archive.writestr(
                    "flutter_bootstrap.js",
                    '_flutter.buildConfig = {"builds":[{"compileTarget":"dart2js","renderer":"canvaskit"},{}]};',
                )
                for relative in (
                    "canvaskit/canvaskit.js", "canvaskit/canvaskit.wasm",
                    "canvaskit/chromium/canvaskit.js", "canvaskit/chromium/canvaskit.wasm",
                    "canvaskit/webparagraph/canvaskit.js", "canvaskit/webparagraph/canvaskit.wasm",
                ):
                    archive.writestr(relative, b"x")
                archive.writestr("canvaskit/oversized.bin", b"x" * (7 * 1024 * 1024 + 1))
            with self.assertRaisesRegex(ValueError, "compressed bytes; limit is .*7 MiB"):
                package_assets.verify_web_archive(archive_path)

            unknown_path = root / "unknown.zip"
            with zipfile.ZipFile(unknown_path, "w", compression=zipfile.ZIP_STORED) as archive:
                archive.writestr("flutter_bootstrap.js", '_flutter.buildConfig = {"builds":[{}]};')
                archive.writestr("canvaskit/oversized.bin", b"x" * (7 * 1024 * 1024 + 1))
            self.assertIsNone(package_assets.verify_web_archive(unknown_path))

    def test_eligible_archive_requires_canvas_kit_js_wasm_pairs(self):
        with tempfile.TemporaryDirectory() as temp:
            archive_path = Path(temp) / "missing.zip"
            with zipfile.ZipFile(archive_path, "w") as archive:
                archive.writestr(
                    "flutter_bootstrap.js",
                    '_flutter.buildConfig = {"builds":[{"compileTarget":"dart2js","renderer":"canvaskit"}]};',
                )
            with self.assertRaisesRegex(ValueError, "missing required JS/WASM files"):
                package_assets.verify_web_archive(archive_path)

    def test_manifest_references_make_filter_fail_closed(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "flutter_bootstrap.js").write_text(
                '_flutter.buildConfig = {"builds":[{"compileTarget":"dart2js","renderer":"canvaskit"}]};',
                encoding="utf-8",
            )
            (root / "flutter_service_worker.json").write_text(
                '{"canvaskit/wimp.wasm":"hash"}', encoding="utf-8"
            )
            asset = root / "canvaskit/wimp.wasm"
            asset.parent.mkdir(parents=True)
            asset.write_bytes(b"keep")
            self.assertEqual(package_assets.filter_web_assets(root), [])
            self.assertEqual(asset.read_bytes(), b"keep")

    def test_preserves_all_assets_for_wasm_mixed_malformed_unknown_or_missing_build_config(self):
        unsafe_configs = (
            '{"builds":[{"compileTarget":"dart2wasm","renderer":"skwasm"}]}',
            '{"builds":[{"compileTarget":"dart2js","renderer":"canvaskit"},{"compileTarget":"dart2wasm"}]}',
            '{"builds":[{"compileTarget":"dart2js"}]}',
            '{"builds":[]}',
            '{"builds":[{}]}',
            '{bad json}',
            '',
        )
        for config in unsafe_configs:
            with self.subTest(config=config), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                (root / "flutter_bootstrap.js").write_text(
                    f"_flutter.buildConfig = {config};" if config else "no build metadata",
                    encoding="utf-8",
                )
                target = root / "canvaskit/skwasm.wasm"
                target.parent.mkdir(parents=True)
                target.write_bytes(b"keep")
                self.assertEqual(package_assets.filter_web_assets(root), [])
                self.assertEqual(target.read_bytes(), b"keep")


class AndroidAbiTests(unittest.TestCase):
    def test_generated_kotlin_gradle_config_limits_app_to_arm64(self):
        with tempfile.TemporaryDirectory() as temp:
            gradle = Path(temp) / "android/app/build.gradle.kts"
            gradle.parent.mkdir(parents=True)
            gradle.write_text("android {\n    defaultConfig {\n        minSdk = 24\n    }\n}\n", encoding="utf-8")
            package_assets.configure_android_arm64(gradle.parents[2])
            content = gradle.read_text(encoding="utf-8")
            self.assertIn('abiFilters.clear()', content)
            self.assertIn('abiFilters += "arm64-v8a"', content)
            self.assertEqual(content.count("abiFilters"), 2)

    def test_generated_gradle_config_rejects_mixed_existing_abi_filters(self):
        with tempfile.TemporaryDirectory() as temp:
            gradle = Path(temp) / "android/app/build.gradle.kts"
            gradle.parent.mkdir(parents=True)
            gradle.write_text(
                'android { defaultConfig { ndk { abiFilters += listOf("arm64-v8a", "x86_64") } } }',
                encoding="utf-8",
            )
            with self.assertRaisesRegex(ValueError, "not arm64-v8a only"):
                package_assets.configure_android_arm64(gradle.parents[2])

    def test_apk_rejects_native_libraries_for_other_abis(self):
        with tempfile.TemporaryDirectory() as temp:
            apk = Path(temp) / "app.apk"
            with zipfile.ZipFile(apk, "w") as archive:
                for path in ("lib/arm64-v8a/libapp.so", "lib/arm64-v8a/libflutter.so", "lib/x86_64/libplugin.so"):
                    archive.writestr(path, b"native")
            with self.assertRaisesRegex(ValueError, "outside arm64-v8a"):
                package_assets.verify_arm64_apk(apk)

    def test_apk_requires_app_and_flutter_native_libraries(self):
        with tempfile.TemporaryDirectory() as temp:
            apk = Path(temp) / "app.apk"
            with zipfile.ZipFile(apk, "w") as archive:
                archive.writestr("lib/arm64-v8a/libplugin.so", b"native")
            with self.assertRaisesRegex(ValueError, "missing required arm64"):
                package_assets.verify_arm64_apk(apk)


if __name__ == "__main__":
    unittest.main()
