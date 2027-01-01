import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  test('math editor config permits local bundled editing without network', () {
    expect(const MathEditorConfig().blockNetworkLoads, isFalse);
    const config = MathEditorConfig(blockNetworkLoads: true);

    expect(config.blockNetworkLoads, isTrue);
    expect(config.loadTimeout, const Duration(seconds: 10));
    expect(config.autoRetryCount, 1);
  });

  test('custom editor source is restricted to packaged asset paths', () {
    const config = MathEditorConfig(editorAssetPath: 'host/editor.html');
    expect(config.resolvedEditorAssetPath, 'host/editor.html');
    expect(
      () => const MathEditorConfig(
        editorAssetPath: 'https://editor.example/editor.html',
      ).resolvedEditorAssetPath,
      throwsArgumentError,
    );
    expect(
      () =>
          const MathEditorConfig(editorAssetPath: 'host/../outside/editor.html')
              .resolvedEditorAssetPath,
      throwsArgumentError,
    );
  });
}
