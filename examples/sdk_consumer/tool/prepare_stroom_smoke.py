#!/usr/bin/env python3
"""Materialize an opt-in, immutable Stroom source fixture for Android smoke CI."""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
REPOSITORY = "JohnXu22786/Stroom"
URL = "https://github.com/JohnXu22786/Stroom.git"
MARKER = re.compile(r"Stroom-Smoke: ([0-9a-f]{40})")
SOURCES = (
    "lib/pages/stroom_math_page.dart",
    "lib/widgets/constrained_text.dart",
    "lib/l10n/app_localizations.dart",
    "lib/l10n/app_localizations_ar.dart",
    "lib/l10n/app_localizations_de.dart",
    "lib/l10n/app_localizations_en.dart",
    "lib/l10n/app_localizations_es.dart",
    "lib/l10n/app_localizations_fr.dart",
    "lib/l10n/app_localizations_ja.dart",
    "lib/l10n/app_localizations_ko.dart",
    "lib/l10n/app_localizations_pt.dart",
    "lib/l10n/app_localizations_zh.dart",
)


def output(key: str, value: str) -> None:
    path = os.environ.get("GITHUB_OUTPUT")
    if path:
        with open(path, "a", encoding="utf-8") as stream:
            stream.write(f"{key}={value}\n")


def main() -> int:
    event_file = os.environ.get("GITHUB_EVENT_PATH")
    if not event_file or not Path(event_file).is_file():
        print("No GitHub PR event; paired Stroom smoke disabled.")
        output("enabled", "false")
        return 0
    event = json.loads(Path(event_file).read_text(encoding="utf-8"))
    pr = event.get("pull_request")
    if not isinstance(pr, dict):
        print("Event has no pull_request; paired Stroom smoke disabled.")
        output("enabled", "false")
        return 0
    base_repo = (pr.get("base") or {}).get("repo") or {}
    head_repo = (pr.get("head") or {}).get("repo") or {}
    if not base_repo.get("full_name") or base_repo.get("full_name") != head_repo.get("full_name"):
        print("Stroom smoke marker is accepted only on same-repository PRs.")
        output("enabled", "false")
        return 0
    body = pr.get("body") or ""
    lines = body.splitlines()
    markers = [line for line in lines if line.startswith("Stroom-Smoke:")]
    if not markers:
        print("No Stroom-Smoke marker; paired smoke disabled.")
        output("enabled", "false")
        return 0
    if len(markers) != 1 or not MARKER.fullmatch(markers[0]):
        raise SystemExit("Expected exactly one standalone 'Stroom-Smoke: <40 lowercase sha>' line.")
    commit = MARKER.fullmatch(markers[0]).group(1)
    with tempfile.TemporaryDirectory(prefix="stroom-smoke-") as temp:
        repository = Path(temp) / "source"
        repository.mkdir()
        subprocess.run(["git", "init", "-q", str(repository)], check=True)
        subprocess.run(["git", "-C", str(repository), "fetch", "--no-tags", "--depth=1", URL, commit], check=True)
        actual = subprocess.check_output(["git", "-C", str(repository), "rev-parse", "FETCH_HEAD^{commit}"], text=True).strip()
        if actual != commit:
            raise SystemExit(f"Fetched object did not match requested immutable commit {commit}.")
        fixture = ROOT / "integration_test" / "stroom_smoke_fixture"
        if fixture.exists():
            shutil.rmtree(fixture)
        for relative in SOURCES:
            try:
                source = subprocess.check_output(["git", "-C", str(repository), "show", f"{commit}:{relative}"])
            except subprocess.CalledProcessError as error:
                raise SystemExit(f"Pinned Stroom source is missing: {relative}") from error
            destination = fixture / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_bytes(source)
    test = ROOT / "integration_test" / "stroom_math_smoke_test.dart"
    test.write_text(TEST_SOURCE, encoding="utf-8")
    print(f"Prepared Stroom smoke from {REPOSITORY}@{commit}.")
    output("enabled", "true")
    return 0


TEST_SOURCE = r'''import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:visual_math/visual_math.dart';

import 'stroom_smoke_fixture/lib/l10n/app_localizations.dart';
import 'stroom_smoke_fixture/lib/pages/stroom_math_page.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Stroom MathLive native editor accepts fraction and root keys', (tester) async {
    await tester.binding.setSurfaceSize(const Size(393, 873));
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh', 'CN'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const StroomMathPage(),
    ));
    final field = find.byType(MathFormulaField).first;
    Future<MathFormulaFieldState> state() async => tester.state<MathFormulaFieldState>(field);
    Future<String> sourceLatex() async => (await state()).widget.controller.text.replaceAll(RegExp(r'[{}\s]'), '');
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      final editor = await state();
      if (editor.ready && editor.hasLoadedNativeEditor && editor.supportsStructuredEditing) break;
    }
    Future<void> expectNativeEditor() async {
      final editor = await state();
      expect(editor.ready, isTrue, reason: 'MathLive initial synchronization did not finish');
      expect(editor.hasLoadedNativeEditor, isTrue, reason: 'MathLive native WebView did not load');
      expect(editor.supportsStructuredEditing, isTrue, reason: 'MathLive fell back to source editing');
    }
    await expectNativeEditor();
    await tester.tap(field);
    for (var i = 0; i < 30 && find.byTooltip('分数：选区放入分子').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    if (find.byTooltip('分数：选区放入分子').evaluate().isEmpty) {
      await tester.tap(find.byTooltip('公式操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开数学键盘'));
      await tester.pumpAndSettle();
    }
    for (var i = 0; i < 40 && find.byTooltip('分数：选区放入分子').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byTooltip('分数：选区放入分子'), findsOneWidget);
    // The marker is consumed by the workflow screenshot watcher only after the
    // actual native editor has passed both readiness assertions.
    // ignore: avoid_print
    await expectNativeEditor();
    print('STROOM_SMOKE_SCREENSHOT=loaded');
    await Future<void>.delayed(const Duration(seconds: 4));
    await tester.tap(find.byTooltip('分数：选区放入分子'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byTooltip('1'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('光标下移 / 切换下层'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('2'));
    for (var i = 0; i < 30 && !(await sourceLatex()).contains(r'\frac12'); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final fractionLatex = await sourceLatex();
    expect(fractionLatex, contains(r'\frac12'));
    // ignore: avoid_print
    await expectNativeEditor();
    print('STROOM_SMOKE_SCREENSHOT=fraction');
    await Future<void>.delayed(const Duration(seconds: 4));
    await tester.tap(find.byTooltip('光标右移'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('加法'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip(r'\sqrt{x}'));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.byTooltip('9'));
    for (var i = 0; i < 30 && !(await sourceLatex()).contains(r'\frac12+\sqrt9'); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final completeLatex = await sourceLatex();
    expect(completeLatex, contains(r'\frac12+\sqrt9'));
    // ignore: avoid_print
    await expectNativeEditor();
    print('STROOM_SMOKE_SCREENSHOT=sqrt');
    await Future<void>.delayed(const Duration(seconds: 4));
    await tester.binding.setSurfaceSize(null);
  });
}
'''

if __name__ == "__main__":
    sys.exit(main())
