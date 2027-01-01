"""Regression checks for Visual Math's intentionally split CI workloads."""

from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
WORKFLOWS = ROOT / ".github" / "workflows"


class CiWorkflowTests(unittest.TestCase):
    def test_main_pull_request_ci_has_three_regular_jobs_without_full_builds(self):
        ci = (WORKFLOWS / "ci.yml").read_text()
        jobs = re.findall(r"^  ([a-z][a-z0-9_-]*):$", ci.split("jobs:\n", 1)[1], re.MULTILINE)

        self.assertEqual(
            jobs,
            ["quality", "package-and-example-tests", "sdk-consumer"],
        )
        self.assertNotIn("./.github/workflows/build-example.yml", ci)
        self.assertFalse((WORKFLOWS / "pr-example-build.yml").exists())
        self.assertIn("flutter-version: 3.47.8", ci)
        self.assertIn("flutter-version: any", ci)
        self.assertIn("Run MathLive bridge tests", ci)

    def test_main_sdk_runtime_keeps_three_smoke_jobs(self):
        runtime = (WORKFLOWS / "sdk-runtime.yml").read_text()
        jobs = re.findall(r"^  ([a-z][a-z0-9_-]*):$", runtime.split("jobs:\n", 1)[1], re.MULTILINE)
        self.assertEqual(jobs, ["web", "linux", "android"])
        self.assertIn("cancel-in-progress: ${{ github.event_name == 'pull_request' }}", runtime)

    def test_manual_nightly_keeps_all_example_builds_and_consumer_builds(self):
        nightly = (WORKFLOWS / "nightly-build.yml").read_text()
        self.assertIn("workflow_dispatch:", nightly)
        self.assertIn("cron: '0 19 * * *'", nightly)
        self.assertIn("uses: ./.github/workflows/build-example.yml", nightly)
        self.assertIn("name: Build SDK consumer for Web and Linux", nightly)
        self.assertIn("flutter build web --release", nightly)
        self.assertIn("flutter build linux --release", nightly)

    def test_consumer_checks_run_latest_even_if_fixed_version_fails(self):
        ci = (WORKFLOWS / "ci.yml").read_text()
        latest = ci.split("      - uses: subosito/flutter-action@v2\n        if: ${{ always() && !cancelled() }}", 1)[1]
        self.assertIn("Resolve latest-stable package dependencies", latest)
        self.assertIn("Resolve latest-stable consumer dependencies", latest)
        self.assertIn("Analyze latest-stable consumer", latest)
        self.assertIn("Test latest-stable consumer", latest)
        self.assertIn("working-directory: fixed\n        run: flutter pub get", ci)
        self.assertIn("working-directory: latest\n        run: flutter pub get", ci)


if __name__ == "__main__":
    unittest.main()
