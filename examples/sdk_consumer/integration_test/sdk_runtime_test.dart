import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:visual_math/visual_math.dart';

import '../test/support/sdk_runtime_host.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('host updates, gestures, recovery, and remount work offline', (
    tester,
  ) async {
    await exerciseSdkRuntime(tester);
  });

  // The offline Linux CI runner installs WebKitGTK 4.1.
  testWidgets('Linux WebKitGTK syncs formula edits and plot commands offline', (
    tester,
  ) async {
    expect(MathFormulaField.supported, isTrue);
    final editor = GlobalKey<MathFormulaFieldState>();
    final canvas = GlobalKey<MathCanvasWebViewState>();
    final source = TextEditingController(text: 'x');
    var loaded = false;
    var plotted = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              MathFormulaField(
                key: editor,
                controller: source,
                mathematical: true,
                onModeChanged: (_) {},
                onActivate: () {},
                onChanged: () {},
                onSubmitted: () {},
                label: 'test',
              ),
              Expanded(
                child: MathCanvasWebView(
                  key: canvas,
                  initialExpression: 'x',
                  onReady: () => loaded = true,
                  onError: fail,
                  onCoordinateUpdate: (points) {
                    plotted = points.any(
                      (p) => p['x'] != 0 && p['y'] == 2 * p['x'],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    Future<void> waitFor(bool Function() done) async {
      for (var i = 0; i < 150 && !done(); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(done(), isTrue);
    }

    await waitFor(() => loaded && editor.currentState!.hasLoadedNativeEditor);
    await canvas.currentState!.setExpression('2*x', {});
    await editor.currentState!.command('insert', '2');
    await waitFor(() => plotted && source.text.contains('2'));
    await tester.pumpWidget(const SizedBox.shrink());
    source.dispose();
  }, skip: !Platform.isLinux);
}
