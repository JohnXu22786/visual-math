import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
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
    tester.widget<TextFormField>(find.byKey(const ValueKey('end'))).onChanged!(
      '50',
    );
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
