import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/src/models/ode_trace.dart';
import 'package:visual_math/src/widgets/vector_field_dialog.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets(
    '2D menu: analytic convergence, multiple seeds, rotation, blow-up, corrections; no ODE in 3D',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(home: MathDrawingPage(initialShowWebView: false)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('视图设置'));
      await tester.pumpAndSettle();
      final entry = find.text('常微分方程与流线');
      await tester.ensureVisible(entry);
      await tester.tap(entry);
      await tester.pumpAndSettle();

      Finder key(String name) => find.byKey(ValueKey('ode-$name'));
      Future<void> enter(String name, String value) async {
        final target = key(name);
        await tester.ensureVisible(target);
        await tester.enterText(target, value);
        await tester.pump();
      }

      Future<List<OdeTrace>> run() async {
        await tester.tap(key('run'));
        await tester.pumpAndSettle();
        final plot = key('plot');
        await tester.ensureVisible(plot);
        final painter =
            tester.widget<CustomPaint>(plot).painter! as VectorFieldPainter;
        return painter.tracks;
      }

      await enter('ys', '1\n2');
      await enter('step', '.25');
      await enter('tolerance', '.01');
      final coarse = await run();
      expect(coarse.length, 2);
      await enter('step', '.125');
      final fine = await run();
      for (var i = 0; i < fine.length; i++) {
        final exact = (i + 1) * math.e;
        final a = coarse[i].samples.last.point.y,
            b = fine[i].samples.last.point.y;
        expect(fine[i].stop, OdeStop.boundary);
        expect(fine[i].samples.last.time, 1);
        expect((b - exact).abs(), lessThan((a - exact).abs() / 8));
        expect(b, closeTo(exact, 2e-6));
        expect(fine[i].error, isNotNull);
      }
      await enter('f', 'y+(');
      await tester.tap(key('run'));
      await tester.pumpAndSettle();
      expect(key('plot'), findsNothing);
      expect(find.textContaining('表达式无效'), findsOneWidget);

      await enter('ys', '0');
      await enter('f', 'min(x,x)');
      final minimum = (await run()).single;
      expect(minimum.stop, OdeStop.boundary);
      expect(minimum.samples.last.point.y, closeTo(.5, 1e-12));
      await enter('f', 'floor(x)');
      final unknown = (await run()).single;
      expect(unknown.stop, OdeStop.unconfirmed);
      expect(find.textContaining('无法确认步内定义域连续'), findsOneWidget);
      await enter('f', '1/(x-0.37)');
      await enter('ys', '0');
      final gap = (await run()).single;
      expect(gap.stop, isNot(OdeStop.boundary));
      expect(gap.samples.last.time, lessThan(.37));
      expect(gap.samples.length, greaterThan(1));
      await enter('f', 'y^2');
      await enter('ys', '1');
      await enter('end', '2');
      await enter('tolerance', '1e-7');
      final explosive = (await run()).single;
      expect(explosive.stop, OdeStop.growth);
      expect(explosive.samples.last.time, allOf(greaterThan(.95), lessThan(1)));
      expect(explosive.samples.last.point.y, greaterThan(100));
      await enter('end', '1.1');
      await enter('step', '1.1');
      await enter('tolerance', '.05');
      for (final endpoint in ['1.1', '1', '1.0000001']) {
        await enter('end', endpoint);
        final loose = (await run()).single;
        expect(loose.stop, OdeStop.growth);
        expect(loose.samples.last.time, allOf(greaterThan(.9), lessThan(1)));
        expect(find.textContaining('疑似爆炸'), findsOneWidget);
      }
      await enter('end', '.95');
      final regularPrefix = (await run()).single;
      expect(regularPrefix.stop, OdeStop.boundary);
      expect(regularPrefix.samples.last.point.y, closeTo(20, .003));
      // Smooth exponential growth also passes the doubling thresholds in
      // amplitude, but its doubling TIMES are constant, not shrinking.
      await enter('f', '4*y');
      await enter('end', '2');
      final smooth = (await run()).single;
      expect(smooth.stop, OdeStop.boundary);
      expect(smooth.samples.last.point.y / math.exp(8), closeTo(1, 1e-4));
      final system = find.text('(x′,y′) = (P,Q)');
      await tester.ensureVisible(system);
      await tester.tap(system);
      await tester.pumpAndSettle();
      await enter('end', '${2 * math.pi}');
      await enter('step', '.125');
      await enter('tolerance', '1e-7');
      await enter('xys', '1,0\n0,1');
      final tracks = await run();
      expect(tracks.length, 2);
      expect(find.textContaining('残差'), findsWidgets);
      for (final trace in tracks) {
        expect(trace.stop, OdeStop.boundary);
        final seed = trace.samples.first.point;
        final next = trace.samples[1].point;
        expect(seed.x * next.y - seed.y * next.x, greaterThan(0));
        for (final sample in trace.samples) {
          final p = sample.point;
          expect(math.sqrt(p.x * p.x + p.y * p.y), closeTo(1, 2e-5));
        }
        expect(trace.samples.last.point.distanceTo(seed), lessThan(2e-5));
      }
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('3D 视图设置'));
      await tester.pumpAndSettle();
      expect(entry, findsNothing);
      expect(find.text('向量场'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
