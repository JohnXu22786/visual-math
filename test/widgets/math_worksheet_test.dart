import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets('deleting the selected row and column keeps paste in the grid', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') return {'text': '7\n8'};
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    MathWorksheetData? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathWorksheet(
            mode: '2d',
            data: MathWorksheetData(
              mode: '2d',
              rawSources: {
                'x': ['1', '2'],
                'y': ['3', '4'],
              },
            ),
            onChanged: (value) => changed = value,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('2d:0:1:1')));
    await tester.pumpAndSettle();
    for (final action in ['删除第 2 行', '删除 y 列', '粘贴表格']) {
      await tester.tap(find.byTooltip(action));
      await tester.pumpAndSettle();
    }
    expect(changed!.rawSources, {
      'x': ['7', '8'],
    });
  });
  testWidgets('phone fits editable and calculated columns together', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 412,
            height: 300,
            child: MathWorksheet(
              mode: '3d',
              data: MathWorksheetData(
                mode: '3d',
                rawSources: {
                  'x': ['3'],
                  'y': ['1'],
                  'z': ['0'],
                },
                calculatedColumns: {'f': 'x+y'},
              ),
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('4.00000').hitTestable(), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('3d:0:0:1')), '2');
    await tester.pump();
    expect(find.text('5.00000').hitTestable(), findsOneWidget);
  });

  testWidgets('phone shows history on the action row and can reach sampling', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 220,
            child: MathWorksheet(
              mode: '2d',
              data: MathWorksheetData(mode: '2d'),
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    expect(
      tester.getCenter(find.byTooltip('撤销')).dy,
      tester.getCenter(find.byTooltip('添加行')).dy,
    );
    await tester.ensureVisible(find.byTooltip('采样范围'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('采样范围'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('step')).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone scroll reaches the final editable spatial column', (
    tester,
  ) async {
    MathWorksheetData? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 280,
            height: 320,
            child: MathWorksheet(
              mode: '3d',
              data: MathWorksheetData(mode: '3d'),
              onChanged: (value) => changed = value,
            ),
          ),
        ),
      ),
    );
    final last = find.byKey(const ValueKey('3d:0:0:2'));
    expect(last.hitTestable(), findsNothing);
    await tester.drag(find.text('x'), const Offset(-220, 0));
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
    await tester.enterText(last, '7');
    await tester.pumpAndSettle();
    expect(changed!.rawSources['z']!.first, '7');
  });

  testWidgets('worksheet edits source cells and persists rows', (tester) async {
    MathWorksheetData? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: MathWorksheet(
              mode: '2d',
              data: MathWorksheetData(
                mode: '2d',
                calculatedColumns: {'f(x)': 'x^2'},
              ),
              onChanged: (value) => changed = value,
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byKey(const ValueKey('2d:0:0:0')), '2');
    await tester.pump();
    expect(changed, isNotNull);
    expect(changed!.rawSources['x']!.first, '2');
    expect(find.text('4.00000'), findsNWidgets(3));
    await tester.tap(find.byTooltip('撤销'));
    await tester.pump();
    expect(changed!.rawSources['x']!.first, '-5');
    expect(find.text('25.0000'), findsNWidgets(2));
    await tester.tap(find.byTooltip('重做'));
    await tester.pump();
    expect(changed!.rawSources['x']!.first, '2');
    expect(find.text('4.00000'), findsNWidgets(3));
  });

  testWidgets('worksheet formula columns evaluate linked expressions', (
    tester,
  ) async {
    MathWorksheetData? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: MathWorksheet(
              mode: '2d',
              data: MathWorksheetData(
                mode: '2d',
                rawSources: {
                  'x': ['3'],
                  'y': ['0'],
                },
                calculatedColumns: {'f(x)': 'x^2'},
              ),
              onChanged: (value) => changed = value,
            ),
          ),
        ),
      ),
    );
    expect(find.text('9.00000'), findsOneWidget);
    expect(changed, isNull);
  });

  testWidgets('worksheet limits generated grids before allocating rows', (
    tester,
  ) async {
    MathWorksheetData? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: MathWorksheet(
              mode: '3d',
              data: MathWorksheetData(mode: '3d'),
              onChanged: (value) => changed = value,
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('end')), findsNothing);
    await tester.tap(find.byTooltip('采样范围'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('end')), '50');
    await tester.pump();
    expect(changed!.sampling['end'], 50);
    await tester.tap(find.byTooltip('生成采样'));
    await tester.pump();
    expect(changed!.rawSources['x']!.length, 11);
  });

  testWidgets('2D sampling keeps y as the independent source value', (
    tester,
  ) async {
    MathWorksheetData? changed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: MathWorksheet(
              mode: '2d',
              data: MathWorksheetData(mode: '2d'),
              onChanged: (value) => changed = value,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('生成采样'));
    await tester.pump();
    expect(changed!.rawSources['y']!.first, '0');
  });

  testWidgets('restored worksheet dimensions are capped before rendering', (
    tester,
  ) async {
    final data = MathWorksheetData(
      mode: '2d',
      rawSources: {
        'x': ['0'],
        for (var index = 0; index < 39; index++) 'c$index': ['1'],
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 500,
            child: MathWorksheet(mode: '2d', data: data, onChanged: (_) {}),
          ),
        ),
      ),
    );
    final table = tester.widget<DataTable>(find.byType(DataTable));
    expect(table.columns, hasLength(34));
    expect(
      evaluateWorksheet(
        MathWorksheetData(
          mode: '2d',
          rawSources: {'x': List.generate(2100, (index) => '$index')},
        ),
      ).rows,
      hasLength(2000),
    );
  });
}
