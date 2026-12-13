import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visual_math/visual_math.dart';

void main() {
  testWidgets('v0.3 public State performance evidence', (tester) async {
    const formulaIterations = 40;
    const sceneIterations = 8;
    const objectCount = 400;
    final graphKey = GlobalKey<MathCanvasState>();
    final sceneKey = GlobalKey<MathCanvas3DState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: MathCanvas(key: graphKey, initialExpression: 'x'),
              ),
              Expanded(child: MathCanvas3D(key: sceneKey)),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final graph = graphKey.currentState!;
    final scene = sceneKey.currentState!;
    final rssBefore = ProcessInfo.currentRss;

    final formulaMicros = <int>[];
    for (var index = 0; index < formulaIterations; index++) {
      final timer = Stopwatch()..start();
      await graph.setExpression('a*x+b', {
        'a': 1 + index * 0.025,
        'b': index * 0.05,
      });
      await tester.pump();
      timer.stop();
      formulaMicros.add(timer.elapsedMicroseconds);
    }
    final sampleCount = graph.curvePoints.length;

    final sceneA = List<Object3D>.generate(
      objectCount,
      (index) => Object3D.point(
        Point3D(index.toDouble() / 10, index.isEven ? 1 : -1, 0),
        label: 'P$index',
      ),
    );
    final sceneB = List<Object3D>.generate(
      objectCount,
      (index) => Object3D.point(
        Point3D(index.toDouble() / 10, index.isEven ? -1 : 1, 1),
        label: 'Q$index',
      ),
    );
    final rssWithSceneInputs = ProcessInfo.currentRss;
    final sceneMicros = <int>[];
    for (var index = 0; index < sceneIterations; index++) {
      final timer = Stopwatch()..start();
      scene.setObjects(index.isEven ? sceneA : sceneB);
      await tester.pump();
      timer.stop();
      sceneMicros.add(timer.elapsedMicroseconds);
    }
    final rssAfter = ProcessInfo.currentRss;
    expect(scene.objects, hasLength(objectCount));
    expect(sampleCount, greaterThan(0));

    debugPrint(
      'SDK_BENCHMARK_JSON ${jsonEncode({'formulaIterations': formulaIterations, 'formulaMedianMs': _medianMs(formulaMicros), 'formulaP95Ms': _percentileMs(formulaMicros, .95), 'curveSamples': sampleCount, 'sceneIterations': sceneIterations, 'sceneObjects': objectCount, 'sceneMedianMs': _medianMs(sceneMicros), 'sceneP95Ms': _percentileMs(sceneMicros, .95), 'rssBeforeBytes': rssBefore, 'rssWithSceneInputsBytes': rssWithSceneInputs, 'rssAfterBytes': rssAfter, 'rssDeltaBytes': rssAfter - rssBefore})}',
    );
  });
}

double _medianMs(List<int> values) => _percentileMs(values, .5);

double _percentileMs(List<int> values, double percentile) {
  final sorted = [...values]..sort();
  final rank = (sorted.length - 1) * percentile;
  final lowerIndex = rank.floor();
  final upperIndex = rank.ceil();
  final fraction = rank - lowerIndex;
  final value =
      sorted[lowerIndex] + (sorted[upperIndex] - sorted[lowerIndex]) * fraction;
  return value / 1000;
}
