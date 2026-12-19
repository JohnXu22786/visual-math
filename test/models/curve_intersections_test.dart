import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

FormulaEntry curve(String input) =>
    FormulaEntry(rawExpression: input, parsed: MathExpression.fromInput(input));

void main() {
  const box = Rect.fromLTRB(-2, -2, 2, 2);

  test('two implicit circles give two distinct transverse roots', () {
    final report = CurveIntersections.solve(
      curve('x^2+y^2=1'),
      curve('(x-1)^2+y^2=1'),
      box,
    );
    expect(report.roots, hasLength(2));
    final irrational = CurveIntersections.solve(
      curve('x^2-2'),
      curve('0'),
      box,
      seeds: const [Offset(1.4142135623730951, 0)],
    );
    expect(irrational.roots.single.status, IntersectionStatus.transverse);
    for (final root in report.roots) {
      expect(root.point.dx, closeTo(.5, 1e-7));
      expect(root.point.dy.abs(), closeTo(.8660254, 1e-7));
      expect(root.residual!.dx.abs(), lessThan(1e-8));
      expect(root.residual!.dy.abs(), lessThan(1e-8));
      expect(root.status, IntersectionStatus.transverse);
    }
  });

  test('multiple explicit starts coalesce at a possible tangency', () {
    final report = CurveIntersections.solve(
      curve('(x-0.3)^2'),
      curve('0'),
      box,
      seeds: const [Offset(-1, 1), Offset(1, 0)],
    );
    expect(report.roots.single.point.dx, closeTo(.3, 1e-7));
    expect(report.roots.single.status, IntersectionStatus.possibleTangency);
    final translated = CurveIntersections.solve(
      curve('10000'),
      curve('10000+x^2'),
      const Rect.fromLTRB(-2, 9998, 2, 10002),
      seeds: const [Offset(0, 10000), Offset(2e-7, 10000), Offset(4e-7, 10000)],
    );
    expect(translated.roots.single.point, const Offset(0, 10000));
    final clipped = CurveIntersections.solve(
      curve('10000'),
      curve('10000+x^2'),
      const Rect.fromLTRB(2e-7, 9998, 2, 10002),
      seeds: const [Offset(2e-7, 10000)],
    );
    expect(clipped.roots, isEmpty);
  });

  test('mixed curves respect parameterized closed and open endpoints', () {
    final shallow = CurveIntersections.solve(
      curve('1000000+0.0001*x'),
      curve('1000000'),
      const Rect.fromLTRB(-2, 999998, 2, 1000002),
      seeds: const [Offset(0, 1000000), Offset(4e-7, 1000000)],
    );
    expect(shallow.roots, isEmpty);
    final parallel = CurveIntersections.solve(
      curve('10000'),
      curve('10000+0.000001*x'),
      const Rect.fromLTRB(-2, 9998, 2, 10002),
      seeds: const [Offset(0, 10000), Offset(2e-7, 10000)],
    );
    expect(parallel.roots, isEmpty);
    final high = CurveIntersections.solve(
      curve('1000000+x'),
      curve('1000000'),
      const Rect.fromLTRB(-2, 999998, 2, 1000002),
      seeds: const [Offset(0, 1000000)],
    );
    expect(high.roots.single.status, IntersectionStatus.transverse);
    final exponential = CurveIntersections.solve(
      curve('2^x'),
      curve('1'),
      box,
      seeds: const [Offset(0, 1)],
    );
    expect(exponential.roots.single.status, IntersectionStatus.transverse);
    final translated = CurveIntersections.solve(
      curve('x=0'),
      curve('y=1000000'),
      const Rect.fromLTRB(-2, 999998, 2, 1000002),
      seeds: const [Offset(0, 1000000)],
    );
    expect(translated.roots.single.status, IntersectionStatus.transverse);
    final near = CurveIntersections.solve(
      curve('x-0.000007'),
      curve('0'),
      const Rect.fromLTRB(0, -1, 1, 1),
      seeds: const [Offset(.000007, 0)],
    );
    expect(near.roots.single.status, IntersectionStatus.transverse);
    final line = curve('x=1')
        .copyWith(domainStartExpression: 'a', parameterValues: {'a': 1});
    final f = curve('x^2');
    final outside = CurveIntersections.solve(
      curve('-0.00000000001').copyWith(domainMax: 0),
      curve('2*y=0').copyWith(domainMin: 0),
      const Rect.fromLTRB(-1, 0, 1, 1),
      seeds: const [Offset.zero],
    );
    expect(outside.roots, isEmpty);
    final roundedOpen = CurveIntersections.solve(
      curve('1'),
      curve('1+x^2').copyWith(domainMin: 0, includeDomainMin: false),
      box,
      seeds: const [Offset(1e-9, 1)],
    );
    expect(roundedOpen.roots, isEmpty);
    final irrationalEndpoint = CurveIntersections.solve(
      curve('x=0').copyWith(domainMax: 0),
      curve('y^2=2').copyWith(domainMin: 0),
      box,
      seeds: const [Offset(0, 1.4142135623730951)],
    );
    expect(
      irrationalEndpoint.roots.single.status,
      IntersectionStatus.sharedEndpoint,
    );
    final rounded = CurveIntersections.solve(
      curve('0.1+0.2').copyWith(domainMax: 0),
      curve('0.3').copyWith(domainMin: 0),
      box,
    );
    expect(rounded.roots.single.point.dy, closeTo(.3, 1e-12));
    expect(
      CurveIntersections.solve(
        line,
        f.copyWith(domainMax: 1),
        box,
      ).roots.single.point,
      const Offset(1, 1),
    );
    expect(
      CurveIntersections.solve(line, f, box).roots.single.point,
      const Offset(1, 1),
    );
    expect(
      CurveIntersections.solve(
        line.copyWith(includeDomainStart: false),
        f,
        box,
      ).roots,
      isEmpty,
    );
    expect(
      CurveIntersections.solve(
        curve('0'),
        curve('x^2').copyWith(domainMin: 0, includeDomainMin: false),
        box,
      ).roots,
      isEmpty,
    );
  });

  test('invalid domains and poles do not yield intersections', () {
    final hole = CurveIntersections.solve(
      curve('x^3/x'),
      curve('0'),
      box,
      seeds: const [Offset(1e-10, 0)],
    );
    expect(hole.roots, isEmpty);
    final shiftedHole = CurveIntersections.solve(
      curve('1'),
      curve('1+x^3/x'),
      box,
      seeds: const [Offset(1e-9, 1)],
    );
    expect(shiftedHole.roots, isEmpty);
    final wrappedHole = CurveIntersections.solve(
      curve('1'),
      curve('1+sin(x^3)/x'),
      box,
      seeds: const [Offset(1e-9, 1)],
    );
    expect(wrappedHole.roots, isEmpty);
    final reciprocal = CurveIntersections.solve(
      curve('1'),
      curve('1+x*x*x*csc(x)'),
      box,
      seeds: const [Offset(1e-9, 1)],
    );
    expect(reciprocal.roots, isEmpty);
    final smooth = CurveIntersections.solve(
      curve('sin(x)/2'),
      curve('0'),
      box,
      seeds: const [Offset.zero],
    );
    expect(smooth.roots.single.status, IntersectionStatus.transverse);
    final offAxis = CurveIntersections.solve(
      curve('1'),
      curve('1+(x-1)^3/(x-1)'),
      box,
      seeds: const [Offset(1.000000001, 1)],
    );
    expect(offAxis.roots, isEmpty);
    final crossingHole = CurveIntersections.solve(
      curve('x^2/x+x^2'),
      curve('0'),
      const Rect.fromLTRB(-.5, -.5, .5, .5),
      seeds: const [Offset(5e-11, 0)],
    );
    expect(crossingHole.roots, isEmpty);
    final jump = CurveIntersections.solve(
      curve('floor(x)+0.000000001'),
      curve('0'),
      box,
      seeds: const [Offset.zero],
    );
    expect(jump.roots, isEmpty);
    final endpointJump = CurveIntersections.solve(
      curve('x=0').copyWith(domainMax: 0),
      curve('floor(y)+0.000000001=0').copyWith(domainMin: 0),
      box,
      seeds: const [Offset.zero],
    );
    expect(endpointJump.roots, isEmpty);
    final steps = CurveIntersections.solve(
      curve('floor(1000000*x)-0.000000001'),
      curve('0'),
      box,
      seeds: const [Offset.zero],
    );
    expect(steps.roots, isEmpty);
    final plateau = CurveIntersections.solve(
      curve('floor(1000000*x+0.25)-1000000+0.000000000001'),
      curve('0'),
      box,
      seeds: const [Offset(1, 0)],
    );
    expect(plateau.roots, isEmpty);
    for (final f in [
      curve('1/x'),
      curve('x').copyWith(domainMinExpression: '1/0'),
    ]) {
      final report = CurveIntersections.solve(f, curve('0'), box);
      expect(report.roots, isEmpty);
      expect(
        report.candidates.any(
          (c) => c.status == IntersectionStatus.invalidDomain,
        ),
        isTrue,
      );
    }
  });

  test(
    'distinguishes stalled iterations from unconfirmed coincident samples',
    () {
      final stalled = CurveIntersections.solve(
        curve('x^2+1'),
        curve('0'),
        box,
        seeds: const [Offset.zero],
      );
      expect(stalled.candidates.single.status, IntersectionStatus.notConverged);
      final same = CurveIntersections.solve(
        curve('x'),
        curve('x'),
        box,
        seeds: const [Offset.zero],
      );
      expect(same.candidates.single.status, IntersectionStatus.unconfirmed);
      expect(same.roots, isEmpty);
      final oblique = CurveIntersections.solve(
        curve('x-(abs(x-y)+abs(y)-abs(x-2*y))=0'),
        curve('0.5*x'),
        box,
        seeds: const [Offset.zero],
      );
      expect(oblique.roots, isEmpty);
      final segment = CurveIntersections.solve(
        curve('0'),
        curve('(abs(x-0.000001)+abs(x+0.000001)-0.000002)^2/10'),
        box,
        seeds: const [Offset.zero],
      );
      expect(segment.roots, isEmpty);
      final ray = CurveIntersections.solve(
        curve('0'),
        curve('0.01*(abs(x)+x)^2'),
        box,
        seeds: const [Offset(-.000001, 0), Offset(-.000002, 0)],
      );
      expect(ray.roots, isEmpty);
      final singular = CurveIntersections.solve(
        curve('x+sqrt(abs(x*y))=0'),
        curve('y-x=0'),
        box,
        seeds: const [Offset.zero],
      );
      expect(singular.candidates.single.status, IntersectionStatus.unconfirmed);
      final plateau = CurveIntersections.solve(
        curve('0'),
        curve('floor(x)'),
        box,
        seeds: const [Offset(.0005, 0)],
      );
      expect(plateau.roots, isEmpty);
      final cusp = CurveIntersections.solve(
        curve('abs(x)'),
        curve('x'),
        box,
        seeds: const [Offset.zero],
      );
      expect(cusp.candidates.single.status, IntersectionStatus.unconfirmed);
      final equivalent = CurveIntersections.solve(
        curve('x^2'),
        curve('(y-x^2)+100000000*(y-x^2)^3=0'),
        box,
        seeds: const [Offset.zero, Offset(1, 1)],
      );
      expect(
        equivalent.candidates.map((c) => c.status),
        everyElement(IntersectionStatus.unconfirmed),
      );
    },
  );

  testWidgets(
    '2D view validates seeds and reports local results on a narrow screen',
    (tester) async {
      tester.view.physicalSize = const Size(360, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final key = GlobalKey<MathCanvasState>();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(body: MathCanvas(key: key)),
        ),
      );
      await tester.pumpAndSettle();
      await key.currentState!.setFormulas([curve('x'), curve('0')]);
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('视图设置'));
      await tap(find.text('曲线交点'));
      await tester.enterText(find.byType(TextField), 'NaN,1');
      await tap(find.text('求解'));
      expect(find.text('请输入范围内的有限坐标'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '0,0\n1,1');
      await tap(find.text('求解'));
      expect(find.textContaining('横截'), findsOneWidget);
      expect(find.textContaining('F='), findsOneWidget);
      await tap(find.text('关闭'));
    },
  );
}
